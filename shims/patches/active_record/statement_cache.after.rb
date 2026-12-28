# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
# Without prepared statements, a StatementCache is compiled into this collector
# (connection.cacheable_query), and the visitors append to one collector,
# whether or not they use what `<<` returns: as a value, the parts each
# visitor method added were lost ("SELECT  FROM \"posts\" ORDER BY ").
require "rubeam/holder"

module ActiveRecord
  class StatementCache
    class PartialQueryCollector
      include RuBEAM::Holder
    end

    # counts the binds it gave out, from a block AssociationScope.create keeps
    class Params
      include RuBEAM::Holder
    end
  end
end

# RuBEAM: `execute` was given a connection, and find_by_sql takes one from the
# pool again: 3 of a find's 40 µs. A model with its own find_by_sql still has
# it called.
module ActiveRecord
  class StatementCache
    alias_method :__rails_initialize, :initialize
    alias_method :__rails_execute, :execute

    def initialize(query_builder, bind_map, model)
      __rails_initialize(query_builder, bind_map, model)
      @__name = "#{model.name} Load"
      @__own_find = model.method(:find_by_sql).owner != ActiveRecord::Base.method(:find_by_sql).owner
    end

    def execute(params, connection, async: false, &block)
      return __rails_execute(params, connection, async: async, &block) if async || @__own_find

      binds = @bind_map.bind(params)
      sql = @query_builder.sql_for(binds, connection)
      result = connection.select_all(sql, @__name, binds, preparable: true, allow_retry: @query_builder.retryable)
      @model._load_from_sql(result, &block)
    rescue ::RangeError
      []
    end
  end
end

# RuBEAM: a bind is the statement's own attribute with another value. For a plain
# integer or string column the native makes it (RuBEAM.Native.Record.bind),
# as QueryAttribute's initialize would.
module ActiveRecord
  class StatementCache
    class BindMap
      alias_method :__rails_bind, :bind

      def bind(values)
        __native__(:Record, :bind, @substitutes, @bound_attributes, values) || __rails_bind(values)
      end
    end
  end
end
