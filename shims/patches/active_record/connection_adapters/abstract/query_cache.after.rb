
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
require "rubeam/holder"

module ActiveRecord
  module ConnectionAdapters
    module QueryCache
      class Store
        include RuBEAM::Holder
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

# A query's key in the cache asks each bind and its type for their `hash`, 15 calls for a query by id. Of plain values
# with Rails' types the key is an Array of these (RuBEAM::Native::Shape.cache_key); Rails' for any other.
module ActiveRecord
  module ConnectionAdapters
    module QueryCache
      private
        def lookup_sql_cache(sql, name, binds)
          key = binds.empty? ? sql : __native__(:Shape, :cache_key, sql, binds) || Store::Key.new(sql, binds)
          result = nil
          @lock.synchronize { result = query_cache[key] }

          ActiveSupport::Notifications.instrument("sql.active_record", cache_notification_info_result(sql, name, binds, result)) if result
          result
        end

        def cache_sql(sql, name, binds)
          key = binds.empty? ? sql : __native__(:Shape, :cache_key, sql, binds) || Store::Key.new(sql, binds)
          result = nil
          hit = true

          @lock.synchronize do
            result = query_cache.compute_if_absent(key) do
              hit = false
              yield
            end
          end

          ActiveSupport::Notifications.instrument("sql.active_record", cache_notification_info_result(sql, name, binds, result)) if hit
          result.dup
        end
    end
  end
end
