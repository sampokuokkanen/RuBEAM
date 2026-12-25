# Corundum: as in Rails, but for `scope_chain_items.inject(klass_scope, &:merge!)`,
# whose result Rails drops: klass_scope itself has to change here, or a join of
# an association with a scope leaves the scope out.
module ActiveRecord
  module Reflection
    class AbstractReflection
      def join_scope(table, foreign_table, foreign_klass)
        predicate_builder = klass.predicate_builder.with(TableMetadata.new(klass, table))
        scope_chain_items = join_scopes(table, predicate_builder)
        klass_scope       = klass_join_scope(table, predicate_builder)

        route = association_route_for_join(foreign_klass)
        where_clause = klass_scope.where_clause
        route.destination_fixed_values.each do |column, value|
          klass_scope._where!(column => value)
        end
        unless scope_chain_items.empty?
          fixed_clause = klass_scope.where_clause - where_clause
          scope_chain_items.each { |item| klass_scope.merge!(item) }
          keep_owner_conditions(klass_scope, Relation::WhereClause.empty, fixed_clause)
        end

        # Add the STI type condition after merging the association scope, so
        # that it is not removed by a condition on the inheritance column in
        # the scope, the same as loading the association.
        if klass.finder_needs_type_condition?
          klass_scope._where!(klass.send(:type_condition, table))
        end

        route.each_match do |origin_column, destination_column|
          destination_attribute = predicate_builder.predicate_attribute(table[destination_column])
          origin_attribute = predicate_builder.predicate_attribute(foreign_table[origin_column])

          klass_scope._where!(destination_attribute.eq(origin_attribute))
        end

        klass_scope
      end
    end
  end
end

# Corundum: a reflection works out its class, keys and inverse when they're first
# asked for, and remembers them. It's a value here: what a copy remembers is gone
# with the copy, and `author.posts` made "Post" from "posts" with the inflector
# several times a call. The first record to use an association has the class
# keep the reflection with those filled in, for all others.
module ActiveRecord
  module Reflection
    module ClassMethods
      alias_method :__rails_reflect_on_association, :_reflect_on_association
      alias_method :__rails_clear_reflections_cache, :clear_reflections_cache

      def _reflect_on_association(association) # :nodoc:
        ((filled = @__filled_reflections) && filled[association.to_sym]) || __rails_reflect_on_association(association)
      end

      def __filled_reflection(association)
        name = association.to_sym
        ((filled = @__filled_reflections) && filled[name]) || begin
          reflection = __rails_reflect_on_association(name)
          return unless reflection

          reflection = reflection.__filled
          @__filled_reflections = (@__filled_reflections || {}).merge(name => reflection)
          reflection
        end
      end

      def clear_reflections_cache # :nodoc:
        __rails_clear_reflections_cache
        @__filled_reflections = nil if @__filled_reflections
      end
    end

    class AssociationReflection
      alias_method :__rails_association_scope_cache, :association_scope_cache

      def __plain? = !scope && !polymorphic? && extensions.empty?

      # The association's statement and scope are kept by what they're made of.
      # (Rails' key is the reflection, an object; as a value it's long to compare.)
      def __statement_key(origin_class, route)
        [origin_class, name, macro, options, route.reference_origin_key&.name, route.reference_destination_key&.name,
         route.origin_key&.name, route.destination_key&.name, route.destination_fixed_values]
      end

      def association_scope_cache(klass, routes, connection, &block)
        return __rails_association_scope_cache(klass, routes, connection, &block) unless __plain?

        klass.cached_find_by_statement(connection, [:association, __statement_key(active_record, routes[0])], &block)
      end
    end

    class ThroughReflection
      def __plain? = false
    end

    class AbstractReflection
      # What using the association asks for in any case (Association#initialize
      # checks the reflection), so nothing is loaded or raised sooner.
      def __filled
        check_validity!
        unless polymorphic?
          klass
          foreign_key_definition
          inverse_of
          association_route unless through_reflection?
        end
        self
      end
    end
  end

  module Associations
    def association(name) # :nodoc:
      association = association_instance_get(name)

      if association.nil?
        unless reflection = self.class.__filled_reflection(name)
          raise AssociationNotFoundError.new(self, name)
        end
        association = reflection.association_class.new(self, reflection)
        association_instance_set(name, association)
      end

      association
    end
  end
end
