# RuBEAM: `core = stmt.cores.first` is a copy, so what's set on it goes back to
# the statement (delete_all and update_all with a join, a limit or a group, and
# distinct_on where the database hasn't it).
module Arel
  module Visitors
    class ToSql
      private
        def build_subselect(key, o)
          stmt             = Nodes::SelectStatement.new
          core             = stmt.cores.first
          core.froms       = o.relation
          core.wheres      = o.wheres
          core.projections = [key]
          core.groups      = o.groups unless o.groups.empty?
          core.havings     = o.havings unless o.havings.empty?
          stmt.cores       = [core]
          stmt.limit       = o.limit
          stmt.offset      = o.offset
          stmt.orders      = o.orders
          stmt
        end

        def emulate_distinct_on(o)
          core = o.cores.first.clone
          partitions = Array.wrap(core.set_quantifier.expr)
          core.set_quantifier = nil
          check_distinct_on_order(partitions, o.orders)

          outer_projections = []
          core.projections = core.projections.flat_map { |projection| distinct_on_projections(projection, core) }
            .each_with_index.map do |(expr, name), i|
              column = Nodes::SqlLiteral.new("__ar_column_#{i}", retryable: true)
              outer_projections << Nodes::As.new(column, name)
              Nodes::As.new(expr, column)
            end

          window = Nodes::Window.new
          window.partitions = partitions
          window.orders = o.orders
          core.projections << row_number_over(window, "__ar_row_number__")

          unless o.orders.empty?
            window = Nodes::Window.new
            window.orders = o.orders
            core.projections << row_number_over(window, "__ar_order__")
          end

          inner = Nodes::SelectStatement.new
          inner.cores[0] = core

          outer = Nodes::SelectStatement.new
          outer.with, outer.limit, outer.offset, outer.lock = o.with, o.limit, o.offset, o.lock
          outer.orders = [Nodes::SqlLiteral.new("__ar_order__", retryable: true)] unless o.orders.empty?
          outer_core = outer.cores.first
          outer_core.from = Nodes::TableAlias.new(Nodes::Grouping.new(inner), Nodes::SqlLiteral.new("__ar_distinct_on__", retryable: true))
          outer_core.projections = outer_projections
          outer_core.wheres << Nodes::SqlLiteral.new("__ar_row_number__ = 1", retryable: true)
          outer.cores = [outer_core]
          outer
        end
    end
  end
end
