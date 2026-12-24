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
