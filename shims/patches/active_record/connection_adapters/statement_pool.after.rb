# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class StatementPool
      include Corundum::Holder

      # Corundum: one Hash of statements, not one per Process.pid. Rails' `cache`
      # returns the inner Hash and `cache[sql] = stmt` writes into it; with
      # values, that wrote into a copy, so no statement was ever kept and every
      # query prepared its own. A Corundum program can't fork, so the pid level
      # has nothing to tell apart.
      def initialize(statement_limit = nil)
        @cache = {}
        @statement_limit = statement_limit || DEFAULT_STATEMENT_LIMIT
      end

      def each(&block)
        @cache.each(&block)
      end

      def key?(key)
        @cache.key?(key)
      end

      def [](key)
        @cache[key]
      end

      def length
        @cache.length
      end

      def []=(sql, stmt)
        while @statement_limit <= @cache.size
          dealloc(@cache.shift.last)
        end
        @cache[sql] = stmt
      end

      def clear
        @cache.each_value do |stmt|
          dealloc stmt
        end
        @cache.clear
      end

      def reset
        @cache.clear
      end

      def delete(key)
        if stmt = @cache.delete(key)
          dealloc(stmt)
        end
        stmt
      end
    end
  end
end

module ActiveRecord
  module ConnectionAdapters
    class StatementPool
      private
        def cache
          @cache
        end
    end
  end
end
