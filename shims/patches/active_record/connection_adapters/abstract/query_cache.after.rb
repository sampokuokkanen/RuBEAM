
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    module QueryCache
      class Store
        include Corundum::Holder
      end
    end
  end
end

# Rails writes these methods when QueryCache is included, in a loop over their
# names: each clears the cache, as what was read may have changed. The hook isn't
# run here (it isn't a class_eval on the class), so they're written out.
module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      def __dirty_query_cache
        ActiveRecord::Base.clear_query_caches_for_current_thread if pool.dirties_query_cache
      end

      def exec_query(...)
        __dirty_query_cache
        super
      end

      def execute(...)
        __dirty_query_cache
        super
      end

      def create(...)
        __dirty_query_cache
        super
      end

      def insert(...)
        __dirty_query_cache
        super
      end

      def update(...)
        __dirty_query_cache
        super
      end

      def update_with_result(...)
        __dirty_query_cache
        super
      end

      def delete(...)
        __dirty_query_cache
        super
      end

      def truncate(...)
        __dirty_query_cache
        super
      end

      def truncate_tables(...)
        __dirty_query_cache
        super
      end

      def rollback_to_savepoint(...)
        __dirty_query_cache
        super
      end

      def rollback_db_transaction(...)
        __dirty_query_cache
        super
      end

      def restart_db_transaction(...)
        __dirty_query_cache
        super
      end

      def exec_insert_all(...)
        __dirty_query_cache
        super
      end
    end
  end
end
