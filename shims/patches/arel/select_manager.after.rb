
# Corundum: in Ruby @ctx is the same object as @ast.cores.last, and changes to
# one show in the other. With values, @ctx is the core being built, and the
# tree is put together where it's read.
module Arel
  class SelectManager
    def ast
      tree = @ast
      tree.cores = [@ctx]
      tree
    end

    # where changes to what join_sources returned go (`arel.join_sources.concat`)
    def __back_join_sources=(joins)
      @ctx.source.right = joins
    end

    # (`arel.projections << x`)
    def __back_projections=(list)
      @ctx.projections = list
    end

    def on(*exprs)
      joins = @ctx.source.right
      join = joins.last
      join.right = Nodes::On.new(collapse(exprs))
      joins[-1] = join
      @ctx.source.right = joins
      self
    end

    def froms = [@ctx.from].compact

    def exists = Arel::Nodes::Exists.new(ast)

    def as(other)
      create_table_alias grouping(ast), Nodes::SqlLiteral.new(other, retryable: true)
    end
  end

  class TreeManager
    def to_sql(engine = nil)
      unless engine
        table = @table.is_a?(Nodes::JoinSource) ? @table.left : @table

        engine = table&.klass || Table.engine
      end

      collector = Arel::Collectors::SQLString.new
      engine.with_connection do |connection|
        connection.visitor.accept(ast, collector).value
      end
    end
  end

  module Nodes
    class SelectStatement
      attr_writer :cores
    end
  end
end
