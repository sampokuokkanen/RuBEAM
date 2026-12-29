# frozen_string_literal: true

# RuBEAM: a pool is an immutable object; its connections are in
# RuBEAM.Native.Pool (Ecto's DBConnection pool), which queues callers and
# replaces a connection whose process died. What a process has checked out is
# in that process (`leases`). Rails' queue, reaper and locks have no
# counterpart: they guard against threads sharing these objects.
#
# Not supported yet: pin_connection! (transactional test fixtures across
# threads) and async queries.
module ActiveRecord
  module ConnectionAdapters
    class NullPool # :nodoc:
      class NullConfig
        def method_missing(...)
          nil
        end
      end
      NULL_CONFIG = NullConfig.new

      def server_version(connection) = connection.get_database_version # :nodoc:
      def schema_reflection = SchemaReflection.new(nil)
      def schema_cache; end
      def query_cache; end
      def connection_descriptor; end
      def checkin(_); end
      def remove(_); end
      def async_executor; end
      def db_config = NULL_CONFIG
      def dirties_query_cache = true
      def pool_transaction_isolation_level; end
      def pool_transaction_isolation_level=(isolation_level)
        raise NotImplementedError, "This method should never be called"
      end
    end

    class ConnectionPool
      module ExecutorHooks # :nodoc:
        class << self
          def run
          end

          # a request (or job) is over: give its connections back, unless one
          # is inside a transaction somebody still has open
          def complete(_outer)
            ConnectionPool.leased_pools.each do |pool|
              transaction = pool.active_connection?.current_transaction
              pool.release_connection if transaction.closed? || !transaction.joinable?
            end
          end
        end
      end

      class << self
        def install_executor_hooks(executor = ActiveSupport::Executor)
          executor.register_hook(ExecutorHooks)
        end

        # the pools this process has a connection of (RuBEAM.Native.Pool)
        def leased_pools = __native__(:Pool, :leased_pools)

        # the pools whose query cache this process has made (Rails: the pools
        # used in this unit of work, which the query cache's executor hooks
        # turn on and clear)
        def each_used_pool(&block)
          (ActiveSupport::IsolatedExecutionState[:active_record_used_pools] || {}).each_value(&block)
        end

        # a value kept per process and pool (query cache, schema cache)
        def local(name, key)
          all = ActiveSupport::IsolatedExecutionState[name] || {}
          found = all[key]
          return found if found
          made = yield
          all = ActiveSupport::IsolatedExecutionState[name] || {}
          all[key] = made
          ActiveSupport::IsolatedExecutionState[name] = all
          made
        end
      end

      attr_reader :pool_config, :db_config, :role, :shard, :handler_id, :max_connections, :checkout_timeout
      alias :size :max_connections

      def initialize(pool_config, handler_id = nil)
        @pool_config = pool_config
        @handler_id = handler_id
        @db_config = pool_config.db_config
        @role = pool_config.role
        @shard = pool_config.shard
        @checkout_timeout = @db_config.checkout_timeout || 5
        # each connection to :memory: is its own database: one, shared in turn
        # (ecto_sqlite3 does the same)
        @max_connections = @db_config.database.to_s == ":memory:" ? 1 : configured_connections
        # how many may be out for a process to keep the one it gave back until its
        # next query (RuBEAM.Native.Pool): none of a pool the app sized
        @keep_within = @max_connections == 1 || size_set? ? 0 : @max_connections / 2
        # what the configuration says of the query cache, which every request makes
        said = @db_config.query_cache
        @query_cache_off = said == false
        @query_cache_max_size = said == false || said == 0 ? nil : Integer === said ? said : QueryCache::DEFAULT_SIZE
      end

      # Rails' default of 5 is for a process that runs Ruby on one core. This one
      # runs it on all of them, for hundreds of requests at a time. A SQLite
      # connection is a file handle, opened when it's first needed; waiting for
      # one costs a request a fifth more CPU.
      def configured_connections # :nodoc:
        return @db_config.max_connections || 5 if size_set?
        16 * __native__(:Server, :schedulers)
      end

      def size_set? # :nodoc:
        set = @db_config.configuration_hash
        set.key?(:max_connections) || set.key?(:pool)
      end

      def key = @pool_config.key
      def inspect = "#<#{self.class.name} env_name=#{db_config.env_name.inspect} role=#{role.inspect}>" # :nodoc:
      def server_version(connection) = @pool_config.server_version(connection)
      def connection_descriptor = @pool_config.connection_descriptor # :nodoc:
      def async_executor = nil
      def automatic_reconnect = true
      def discarded? = false # :nodoc:
      def activate = self
      def activated? = true

      def schema_reflection
        ConnectionPool.local(:active_record_schema_reflections, key) { SchemaReflection.new(db_config.lazy_schema_cache_path) }
      end

      def schema_cache = BoundSchemaReflection.new(schema_reflection, self)

      def migration_context = MigrationContext.new(migrations_paths, schema_migration, internal_metadata) # :nodoc:
      def migrations_paths = db_config.migrations_paths || Migrator.migrations_paths # :nodoc:
      def schema_migration = SchemaMigration.new(self) # :nodoc:
      def internal_metadata = InternalMetadata.new(self) # :nodoc:

      # --- this process's connection ---------------------------------------
      def active_connection? = __native__(:Pool, :leased, key)
      alias_method :active_connection, :active_connection? # :nodoc:

      # checked out until release_connection (or the process ends)
      def lease_connection
        conn = active_connection? || checkout
        __native__(:Pool, :lease, key, self, conn, true)
        conn
      end

      def permanent_lease? # :nodoc:
        __native__(:Pool, :leased, key).nil?
      end

      def release_connection(_existing_lease = nil)
        conn = active_connection?
        return false unless conn
        checkin(conn)
        true
      end

      # nested calls get the same connection; the outermost one gives it back
      def with_connection(prevent_permanent_checkout: false)
        key = self.key
        conn = __native__(:Pool, :leased, key)

        if conn
          return yield(conn) unless prevent_permanent_checkout

          sticky_was = __native__(:Pool, :lease_sticky, key)
          __native__(:Pool, :lease, key, self, conn, false)
          begin
            yield conn
          ensure
            now = __native__(:Pool, :leased, key)
            __native__(:Pool, :lease, key, self, now, sticky_was) if now
          end
        else
          conn = checkout
          __native__(:Pool, :lease, key, self, conn, false)
          begin
            yield conn
          ensure
            # (lease_connection inside the block keeps it)
            now = __native__(:Pool, :lease_over, key, prevent_permanent_checkout ? true : false)
            __give_back(now) if now
          end
        end
      end

      def checkout(checkout_timeout = @checkout_timeout)
        # (the one this process gave back last, still leased: see checkin)
        conn = __native__(:Pool, :again, key)
        return conn if conn

        got = __native__(:Pool, :checkout, key, max_connections, (checkout_timeout * 1000).to_i)
        unless got
          raise ConnectionTimeoutError, "could not obtain a connection from the pool within #{checkout_timeout} seconds; all pooled connections were in use"
        end

        conn = nil
        begin
          conn = got[0] || new_connection
          conn.lease
          conn.clean!
          conn.query_cache = query_cache
          conn
        rescue Exception
          __native__(:Pool, :discard, key, conn)
          raise
        end
      end

      def checkin(conn)
        __native__(:Pool, :unlease, key)
        __give_back(conn)
      end

      def __give_back(conn) # :nodoc:
        # Expiring a connection and leasing it again is 4 µs, for each query of a
        # request. When this process keeps it (RuBEAM.Native.Pool) and neither
        # would change anything, it stays as it is until the process takes it again,
        # or ends and the native expires it.
        return if @keep_within > 0 && conn.__as_leased? && __native__(:Pool, :keep_leased, key, conn, @keep_within)

        conn.expire
        __native__(:Pool, :checkin, key, conn, @keep_within)
        nil
      end

      def remove(conn)
        __native__(:Pool, :unlease, key)
        __native__(:Pool, :discard, key, conn)
        nil
      end

      def new_connection # :nodoc:
        connection = db_config.new_connection
        connection.pool = self
        connection
      end

      # --- the whole pool ----------------------------------------------------
      def connected?
        active_connection? ? active_connection?.connected? : __native__(:Pool, :started, key)
      end

      # only this process's: the others' belong to their processes
      def connections = [active_connection?].compact

      def disconnect(_raise_on_acquisition_timeout = true)
        conn = active_connection?
        if conn
          conn.disconnect!
          remove(conn)
        end
        __native__(:Pool, :stop, key)
        # its query cache went with the connection: the next write mustn't clear it
        [:active_record_used_pools, :active_record_query_caches].each do |name|
          all = ActiveSupport::IsolatedExecutionState[name]
          ActiveSupport::IsolatedExecutionState[name] = all.except(key) if all
        end
        nil
      end
      alias_method :disconnect!, :disconnect
      alias_method :discard!, :disconnect

      def clear_reloadable_connections(_raise = true)
      end

      def clear_reloadable_connections!
      end

      # idle connections, dead owners and keepalive are DBConnection's job
      def reap
      end

      def flush(_minimum_idle = nil)
      end

      def flush!
      end

      def stat
        free, waiting, idle = __native__(:Pool, :stat, key)
        started = __native__(:Pool, :started, key)
        # (connections are opened as needed and the last given back is used
        # first, so fewer than size may be open: RuBEAM.Native.Pool)
        busy = started ? size - free : 0
        { size: size, connections: busy + idle, busy: busy, dead: 0, idle: idle, waiting: waiting, checkout_timeout: checkout_timeout }
      end

      def pin_connection!(_lock_thread) # :nodoc:
        raise NotImplementedError, "pin_connection!: transactional fixtures aren't supported on RuBEAM yet"
      end

      def schedule_query(future_result) = future_result.execute_or_skip # :nodoc:

      # --- transactions --------------------------------------------------------
      def pool_transaction_isolation_level
        ActiveSupport::IsolatedExecutionState["activerecord_pool_transaction_isolation_level_#{db_config.name}"]
      end

      def pool_transaction_isolation_level=(isolation_level)
        ActiveSupport::IsolatedExecutionState["activerecord_pool_transaction_isolation_level_#{db_config.name}"] = isolation_level
      end

      def with_pool_transaction_isolation_level(isolation_level, transaction_open) # :nodoc:
        return yield if ActiveRecord.default_transaction_isolation_level.nil?

        old_level = pool_transaction_isolation_level
        if transaction_open && old_level != ActiveRecord.default_transaction_isolation_level
          raise ActiveRecord::TransactionIsolationError, "cannot set default isolation level while transaction is open"
        end
        begin
          self.pool_transaction_isolation_level = isolation_level
          yield
        ensure
          self.pool_transaction_isolation_level = old_level
        end
      end

      # --- query cache: this process's ---------------------------------------
      def query_cache
        all = ActiveSupport::IsolatedExecutionState[:active_record_query_caches]
        made = all && all[key]
        return made if made

        ConnectionPool.local(:active_record_used_pools, key) { self }
        cache = QueryCache::Store.new(Concurrent::AtomicFixnum.new, @query_cache_max_size)
        cache.enabled = true if !@query_cache_off && QueryCache.enabled_by_default
        # (a new hash each time: a literal is made in one step)
        ActiveSupport::IsolatedExecutionState[:active_record_query_caches] = all ? all.merge(key => cache) : { key => cache }
        cache
      end

      def prepare_query_cache(cache) # :nodoc:
        cache.enabled = QueryCache.enabled_by_default && !@query_cache_off
        cache.dirties = true
        cache.clear
        cache
      end

      def set_query_cache(enabled, dirties)
        cache = query_cache
        was = [cache.enabled, cache.dirties]
        cache.enabled = enabled
        cache.dirties = dirties
        was
      end

      def disable_query_cache(dirties: true)
        was = set_query_cache(false, dirties)
        begin
          yield
        ensure
          set_query_cache(was[0], was[1])
        end
      end

      def enable_query_cache
        was = set_query_cache(true, true)
        begin
          yield
        ensure
          set_query_cache(was[0], was[1])
        end
      end

      def enable_query_cache!
        set_query_cache(true, true)
      end

      def disable_query_cache!
        set_query_cache(false, true)
      end

      def reset_query_cache! # :nodoc:
        prepare_query_cache(query_cache)
      end

      def query_cache_enabled = query_cache.enabled
      def dirties_query_cache = query_cache.dirties

      def clear_query_cache
        query_cache.clear
      end
    end
  end
end
