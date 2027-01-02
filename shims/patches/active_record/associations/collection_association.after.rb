# RuBEAM: what changes an association asks first whether this thread may
# (association.after.rb)
module ActiveRecord
  module Associations
    class CollectionAssociation
      alias_method :__rails_build, :build

      def build(attributes = nil, &block)
        __changing
        __rails_build(attributes, &block)
      end

      alias_method :__rails_concat, :concat

      def concat(*records)
        __changing
        __rails_concat(*records)
      end

      alias_method :__rails_delete_all, :delete_all

      def delete_all(dependent = nil)
        shared = __changing
        result = __rails_delete_all(dependent)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_destroy_all, :destroy_all

      def destroy_all
        __changing
        __rails_destroy_all
      end

      alias_method :__rails_delete, :delete

      def delete(*records)
        shared = __changing
        result = __rails_delete(*records)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_destroy, :destroy

      def destroy(*records)
        shared = __changing
        result = __rails_destroy(*records)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_replace, :replace

      def replace(other_array)
        shared = __changing
        result = __rails_replace(other_array)
        __native__(:Kept, :changed, self) if shared
        result
      end

      private
        alias_method :__rails_create_record, :_create_record

        def _create_record(attributes, raise = false, &block)
          __changing
          __rails_create_record(attributes, raise, &block)
        end

        alias_method :__rails_merge_target_lists, :merge_target_lists

        # (loading it brings the records that were already in it up to date: the thread's
        # copies of them)
        def merge_target_lists(persisted, memory)
          __rails_merge_target_lists(persisted, __native__(:Kept, :own, memory))
        end
    end
  end
end

# RuBEAM: `shop.products.find(id)` made a relation of the association's scope, then two more of that, for a
# statement that only differs in the two keys. It's kept like find's own (core.after.rb) and the association's
# (association.after.rb), for the associations whose scope is kept; the others go Rails' way.
module ActiveRecord
  module Associations
    class CollectionAssociation
      alias_method :__rails_find, :find

      def find(*args)
        id = args[0]
        return __rails_find(*args) unless args.length == 1 && (Integer === id || String === id) && !@association_scope &&
          !owner.new_record? && __plain? && !(loaded? && options[:inverse_of]) && String === klass.primary_key

        routes = reflection.association_route_chain(origin_class: owner.class, destination_class: klass)
        origin = routes[0].reference_origin_key&.name
        # (as making the scope does: it's this key until a reset)
        @__scope_key = owner.read_attr(origin) if @__scope_key.nil? && String === origin
        key = @__scope_key
        return __rails_find(*args) if key.nil? || !(String === origin) || !__key_plain?(routes[0])

        found = klass.with_connection do |c|
          statement = klass.cached_find_by_statement(c, [:association_find, reflection.__statement_key(owner.class, routes[0])]) do |params|
            as = AssociationScope.create { |_, column| params.bind(column) }
            target_scope.merge!(as.scope(self, routes)).where(klass.primary_key => params.bind(:__id)).limit(1)
          end
          values = routes[0].__one_key? ? { origin => key, :__id => id } : ->(name) { name == :__id ? id : name == origin ? key : owner.read_attr(name) }

          if reflection.inverse_of || __marks_strict_loading?
            statement.execute(values, c) do |record|
              set_inverse_instance_from_queries(record)
              set_strict_loading(record)
            end
          else
            statement.execute(values, c)
          end
        end
        found.first || scope.raise_record_not_found_exception!(id, 0, 1)
      end
    end
  end
end

# RuBEAM: `shop.products.listed.order(:id).limit(20).to_a`, written out in the program (RuBEAM.KeptQueries): the statement is
# kept as `find`'s above is, by the association and the chain, and the owner's key and the chain's values are put in.
# Otherwise, and for an association whose scope isn't kept, the chain runs as written.
module ActiveRecord
  module Associations
    class CollectionProxy
      def __kept_through(key, columns, values, ending, models, &chain)
        kept, found = @association.__kept_chain(key, columns, values, ending, models, &chain)
        kept ? found : __kept_ending(yield(self, values), ending)
      end
    end

    class CollectionAssociation
      # [whether it was kept, what it found]
      def __kept_chain(key, columns, values, ending, models)
        origin, statement_key, model, statements = __chain_facts
        return if origin.nil? || @association_scope || owner.new_record? || model.scope_attributes? || model.global_current_scope || !model.__keepable?(values)

        @__scope_key = owner.read_attr(origin) if @__scope_key.nil?
        own = @__scope_key
        return if own.nil?

        model.with_connection do |c|
          statement, asked = statements[c.prepared_statements].compute_if_absent([statement_key, key]) do
            if models.nil? || models.include?(model.name)
              model.__kept_statement(key, columns, ending) do
                routes = __routes
                StatementCache.create(c) do |params|
                  as = AssociationScope.create { |_, column| params.bind(column) }
                  on = target_scope.merge!(as.scope(self, routes))
                  yield(on, (0...values.size).map { |i| params.bind(i) }).__kept_relation(ending)
                end
              end
            else
              []
            end
          end
          next if statement.nil? || asked && !model.__bound_plainly?(asked, values)

          given = { origin => own }
          values.each_with_index { |value, i| given[i] = value }
          case ending
          when :to_a, :records then [true, __kept_records(statement, given, c)]
          when :first, :last then [true, __kept_records(statement, given, c).first]
          else [true, model.__kept_answer(statement, given, c, ending)]
          end
        end
      end

      private
        # What a chain asks of the association, kept until a setting changes: [the owner's column, the key of its
        # statements, its model, the model's statements, the options it was declared with]; no column for one whose scope
        # isn't kept, that binds more than one key, or has methods of its own (one may be in the chain)
        def __chain_facts
          facts = __native__(:Facts, :get, [:chain, reflection.name], owner.class)
          # (an owner loaded before its association was declared again has the earlier reflection)
          return facts unless :__missing__ == facts || reflection.scope || reflection.options != facts[4]

          origin = (route = __routes[0]).reference_origin_key&.name if reflection.__plain? && !disable_joins && !CollectionProxy.rubeam_own(reflection)
          __native__(:Facts, :keep, [:chain, reflection.name], owner.class,
            String === origin && route.__one_key? && __key_plain?(route) ? [origin, [:through, reflection.__statement_key(owner.class, route)], klass, klass.schema_context.find_by_statement_cache, reflection.options] : [nil, nil, nil, nil, reflection.options])
        end

        # Whether the owner's key is bound as it is: one that the other column's type may take for nil (`normalizes`) is
        # written IS NULL
        def __key_plain?(route)
          name = route.reference_destination_key&.name
          facts = __native__(:Facts, :get, [:plain_key, name], klass)
          return facts unless :__missing__ == facts

          __native__(:Facts, :keep, [:plain_key, name], klass,
            [*name].none? { |column| (type = klass.type_for_attribute(column)).respond_to?(:subtype) || type.respond_to?(:normalizer) })
        end

        def __routes = reflection.association_route_chain(origin_class: owner.class, destination_class: klass)

        # (as AssociationRelation#exec_queries does with what it loads)
        def __kept_records(statement, given, connection)
          marks = __marks_strict_loading?
          if !marks && klass.__loads_plainly?
            records = statement.__records(given, connection)
            records.each { |record| set_inverse_instance_from_queries(record) } unless __note_inverses(records)
            records
          else
            statement.__records(given, connection) do |record|
              set_inverse_instance_from_queries(record)
              set_strict_loading(record) if marks
            end
          end
        end
    end
  end
end
