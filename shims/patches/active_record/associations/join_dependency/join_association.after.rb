# Corundum: as in Rails, but the last join is taken out, given the other
# constraints and put back: `append_constraints(joins.last, …)` changes a copy here,
# as does `right = join.right; right.expr = …`. And the scope gets the tracker
# itself, where Rails gives it the tracker's Hash.
module ActiveRecord
  module Associations
    class JoinDependency
      class JoinAssociation
        def join_constraints(foreign_table, foreign_klass, join_type, alias_tracker)
          joins = []
          chain = []

          reflection_chain = reflection.chain
          reflection_chain.each_with_index do |reflection, index|
            table, terminated = yield reflection, reflection_chain.drop(index)
            @table ||= table

            if terminated
              foreign_table, foreign_klass = table, reflection.klass
              break
            end

            chain << [reflection, table]
          end

          # The chain starts with the target table, but we want to end with it here (makes
          # more sense in this context), so we reverse
          chain.reverse_each do |reflection, table|
            klass = reflection.klass

            scope = reflection.join_scope(table, foreign_table, foreign_klass)

            if scope.distinct_on_values.any?
              raise ArgumentError, "Cannot join or eager load the association '#{reflection.name}', its scope uses distinct_on. Use preload instead."
            end

            unless scope.references_values.empty?
              associations = scope.eager_load_values | scope.includes_values

              unless associations.empty?
                scope.joins! scope.construct_join_dependency(associations, Arel::Nodes::OuterJoin)
              end
            end

            # Build the scope with a copy of the aliases, and keep the copy only
            # if its joins are used below. Otherwise the tables of the unused
            # joins would make later joins of the same tables use an alias.
            aliases = alias_tracker
            unless scope.joins_values.empty? && scope.left_outer_joins_values.empty?
              aliases = alias_tracker.__copy
            end
            arel = scope.arel(aliases)
            nodes = arel.constraints.first

            if nodes.is_a?(Arel::Nodes::And)
              others = nodes.children.extract! do |node|
                !Arel.fetch_attribute(node) { |attr| attr.relation.name == table.name }
              end
            end

            joins << join_type.new(table, Arel::Nodes::On.new(nodes))

            if others && !others.empty?
              joins.concat arel.join_sources
              join = joins.pop
              append_constraints(join, others)
              joins << join
              alias_tracker.__aliases = aliases.aliases
            end

            # The current table in this iteration becomes the foreign table in the next
            foreign_table, foreign_klass = table, klass
          end

          joins
        end

        private
          def append_constraints(join, constraints)
            if join.is_a?(Arel::Nodes::StringJoin)
              join.left = Arel::Nodes::And.new([join.left] + constraints)
            else
              join.right = Arel::Nodes::On.new(Arel::Nodes::And.new([join.right.expr] + constraints))
            end
          end
      end
    end
  end
end
