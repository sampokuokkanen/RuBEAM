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
        return __rails_find(*args) if key.nil? || !(String === origin)

        found = klass.with_connection do |c|
          statement = klass.cached_find_by_statement(c, [:association_find, reflection.__statement_key(owner.class, routes[0])]) do |params|
            as = AssociationScope.create { |_, column| params.bind(column) }
            target_scope.merge!(as.scope(self, routes)).where(klass.primary_key => params.bind(:__id)).limit(1)
          end
          values = ->(name) { name == :__id ? id : name == origin ? key : owner.read_attr(name) }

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
