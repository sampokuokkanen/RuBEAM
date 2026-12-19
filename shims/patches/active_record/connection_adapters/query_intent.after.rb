
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class QueryIntent
      include Corundum::Holder
      attr_writer :arel
    end
  end
end

# Corundum: SQL compiled from an Arel tree is kept by value (Corundum::Native::Memo):
# an Arel tree is a value here, and its SQL follows from it, the adapter's class
# and whether statements are prepared. Building it took 40 µs of a 300 µs query.
# Kept only when the SQL has no bound values (with them, the tree holds values
# that change from query to query).
module ActiveRecord
  module ConnectionAdapters
    class QueryIntent
      private
        def compile_arel!
          return if @raw_sql || !@arel

          key = [adapter.class, adapter.prepared_statements, @prepare, @allow_retry, @arel] if @binds.empty?
          found = key ? __native__(:Memo, :get, :sql, key) : :__missing__

          if found == :__missing__
            @raw_sql, @binds, @prepare, @allow_retry = adapter.to_sql_and_binds(@arel, @binds, @prepare, @allow_retry)
            __native__(:Memo, :put, :sql, key, [@raw_sql, @prepare, @allow_retry]) if key && @binds.empty?
          else
            @raw_sql, @prepare, @allow_retry = found
          end

          nil
        end
    end
  end
end
