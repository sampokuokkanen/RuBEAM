# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder). A
# record keeps its association in a Hash and then changes it: `comment.post =
# Post.new` puts the target in the association, which saving the comment has to
# find there.
require "rubeam/holder"

module ActiveRecord
  module Associations
    class Association
      include RuBEAM::Holder
      include RuBEAM::Kept
    end
  end
end

# RuBEAM: the scope of a plain association (no scope of its own, extensions,
# or default or current scopes) is the same for every owner but for the owner's
# key, and Rails built it for each: 60 µs. It's kept with the model's find
# statements, and the key put in. The relation is as Rails makes it.
#
# Loading one built the scope only to ask it whether the statement kept for the
# association will do. For these it always does.
module ActiveRecord
  module Associations
    class Association
      alias_method :__rails_scope, :scope
      alias_method :__rails_reset_scope, :reset_scope
      alias_method :__rails_find_target, :find_target

      def scope(routes = nil)
        __kept_scope(routes) || __rails_scope(routes)
      end

      def reset_scope
        @__scope_key = nil
        __rails_reset_scope
      end

      private
        def __kept_scope(routes)
          # (Rails' own, once made, keeps the owner's key of then)
          return if @association_scope || owner.new_record? || !__plain?

          routes ||= reflection.association_route_chain(origin_class: owner.class, destination_class: klass)
          kept = klass.schema_context.find_by_statement_cache[true]
          key = [:scope, reflection.__statement_key(owner.class, routes[0])]
          template = kept[key]
          if template.nil?
            template = __scope_template(routes) || false
            kept[key] = template
          end
          return unless template

          values, column, origin = template
          @__scope_key = owner.read_attr(origin) if @__scope_key.nil?
          return unless filled = __native__(:Shape, :fill_scope, values, column, @__scope_key)

          relation = AssociationRelation.create(klass, self)
          relation.instance_variable_set(:@values, filled)
          relation
        end

        def __scope_template(routes)
          origin, column = routes[0].reference_origin_key&.name, routes[0].reference_destination_key&.name
          constrained = false
          routes[0].each_constraint { constrained = true }
          # (a composite key's name is an Array)
          return unless String === origin && String === column && !constrained

          values = __rails_scope(routes).instance_variable_get(:@values)
          # (the key taken when the association was first used stays)
          key = @__scope_key
          reset_scope
          @__scope_key = key
          [values, column, origin] if __native__(:Shape, :scope_template, values, column, owner.read_attr(origin))
        end

        def __plain?
          reflection.__plain? && !disable_joins && !klass.scope_attributes? && !klass.global_current_scope
        end

        def find_target(async: false)
          return __rails_find_target(async: async) if async || !__plain? || reflection.active_record.has_default_scope?

          if violates_strict_loading?
            Base.strict_loading_violation!(owner: owner.class, reflection: reflection)
          end

          routes = reflection.association_route_chain(origin_class: owner.class, destination_class: klass)
          # (making the scope, Rails takes the owner's key: it's this one until a reset)
          origin = routes[0].reference_origin_key&.name
          @__scope_key = owner.read_attr(origin) if @__scope_key.nil? && String === origin
          klass.with_connection do |c|
            sc = reflection.association_scope_cache(klass, routes, c) do |params|
              as = AssociationScope.create { |_, column| params.bind(column) }
              target_scope.merge!(as.scope(self, routes))
            end

            values = String === origin && routes[0].__one_key? ? { origin => owner.read_attr(origin) } : ->(name) { owner.read_attr(name) }
            marks = __marks_strict_loading?
            if !marks && reflection.inverse_of && klass.__loads_plainly?
              records = sc.execute(values, c)
              records.each { |record| set_inverse_instance(record) } unless __note_inverses(records)
              records
            elsif marks || reflection.inverse_of
              sc.execute(values, c) do |record|
                set_inverse_instance(record)
                set_strict_loading(record)
              end
            else
              sc.execute(values, c)
            end
          end
        end

        # whether set_strict_loading would change a record just loaded (a subclass, by its
        # row's type, may have settings of its own)
        public def __marks_strict_loading?
          always, mode = klass.__strict_loading_facts
          always || owner.strict_loading_n_plus_one_only? || owner.strict_loading_mode != mode
        end
    end
  end
end

# RuBEAM: a thread only reads a record that a class keeps (RuBEAM.Kept). What it notes in
# the record's associations is its own, so the methods that change one ask first, before
# they change the database: whether the other threads would go on seeing the records as
# they were, or a key or a counter in the owner would have to change with them.
module ActiveRecord
  module Associations
    class Association
      # Whether it's kept, and this is the program, which may change it.
      def __changing(building: false)
        return __native__(:Kept, :shared?, owner) unless __native__(:Kept, :read_only?, owner)

        in_owner = collection? ? reflection.has_cached_counter? : reflection.belongs_to?
        __native__(:Kept, :changeable, owner) if in_owner
        __native__(:Kept, :changeable, self) unless building && __native__(:Kept, :none?, self)
        through_association.__changing if is_a?(ThroughAssociation)
        false
      end

      alias_method :__rails_reload, :reload

      def reload(force = false)
        __native__(:Kept, :changeable, self) if force
        __rails_reload(force)
      end
    end
  end
end

# RuBEAM: a record loaded through `shop.products` has `product.shop` already. Rails makes the
# product's association for it and sets it, 16 µs a record, and most are never asked. Here
# the record notes its owner (@__inverse), and the association is made when something looks at
# the record's associations. That's for a plain belongs_to with one key, where the record's is
# the owner's; the others go Rails' way.
module ActiveRecord
  module Associations
    class Association
      alias_method :__rails_set_inverse_instance, :set_inverse_instance
      alias_method :__rails_set_inverse_instance_from_queries, :set_inverse_instance_from_queries

      def set_inverse_instance(record)
        __note_inverse(record) || __rails_set_inverse_instance(record)
        record
      end

      def set_inverse_instance_from_queries(record)
        __note_inverse(record) || __rails_set_inverse_instance_from_queries(record)
        record
      end

      # all of a load's records, in one pass (RuBEAM.Native.Record.note_inverse); false when one of them can't take the note
      def __note_inverses(records)
        return true if records.empty?
        record = records[0]
        to = @__inverse_to
        to = @__inverse_to = __inverse_to(record) if to.nil? || !to[0].equal?(record.class)
        return false unless name = to[1]
        key = owner._read_attribute(to[3])
        return false if key.nil?
        __native__(:Record, :note_inverse, records, to[2], [name, owner, key])
      end

      # What inversed_from_queries leaves, for a record that had this key when it was noted
      def __inversed(owner, key)
        @target = owner
        @loaded = true
        @stale_state = key
      end

      private
        def __note_inverse(record)
          to = @__inverse_to
          to = @__inverse_to = __inverse_to(record) if to.nil? || !to[0].equal?(record.class)
          return false unless name = to[1]
          # (not one that was built, or loaded without the key)
          key = owner._read_attribute(to[3])
          return false if key.nil? || !record._has_attribute?(to[2]) || record._read_attribute(to[2]) != key
          record.__note_inverse(name, owner, key)
        end

        # [the record's class, the belongs_to's name, its key, the owner's], or without a name
        def __inverse_to(record)
          other = [record.class, nil]
          return other if reflection.through_reflection? || reflection.belongs_to? || reflection.polymorphic?

          kept = klass.schema_context.find_by_statement_cache[true]
          at = [:inverse, owner.class, reflection.name, record.class]
          kept[at] ||= __make_inverse_to(record) || other
        end

        def __make_inverse_to(record)
          # (whether this record was loaded with the key is asked of each: __note_inverse)
          return unless inverse = inverse_reflection_for(record)
          return unless inverse.association_class.equal?(BelongsToAssociation)
          return unless record.class._reflect_on_association(inverse.name).equal?(inverse)

          route = inverse.association_route(origin_class: record.class, destination_class: owner.class)
          column, origin = route._origin_key.name, route._destination_key.name
          return unless String === column && String === origin
          return unless route._reference_origin_key.name == column
          return if route.match_normalizers(origin_class: record.class, destination_class: owner.class).any?

          [record.class, inverse.name, column, origin]
        end
    end
  end

  module Associations
    def __note_inverse(name, owner, key) # :nodoc:
      # (one note a record: its other owners' associations are made as Rails does)
      return false if @__inverse || association_cached?(name)
      @__inverse = [name, owner, key]
      true
    end

    def association_cached?(name) # :nodoc:
      @association_cache&.key?(name) || (!@__inverse.nil? && @__inverse[0] == name)
    end

    def initialize_dup(*) # :nodoc:
      @association_cache = @__inverse = nil
      super
    end

    protected
      def association_cache # :nodoc:
        __own_inverse if @__inverse
        @association_cache ||= {}
      end

    private
      def association_instance_get(name)
        __own_inverse if @__inverse && @__inverse[0] == name
        @association_cache && @association_cache[name]
      end

      def association_instance_set(name, association)
        (@association_cache ||= {})[name] = association
      end

      def __own_inverse
        name, owner, key = @__inverse
        # (the association has the owner from here on, or another one once it's assigned. A record that a
        # class keeps is read by threads that each make their own association, and may again.)
        @__inverse = nil unless __native__(:Kept, :shared?, self)
        return if @association_cache&.key?(name)

        reflection = self.class.__filled_reflection(name)
        association = reflection.association_class.new(self, reflection)
        association.__inversed(owner, key)
        association_instance_set(name, association)
      end
  end
end
