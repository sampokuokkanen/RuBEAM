# frozen_string_literal: true

# Corundum: Rails' connection handler over a registry of immutable pool objects
# that every process reads (Corundum.Native.Pool), as Ecto keeps its repos'.
# The API is Rails' own; pool managers, their locks and fork handling are gone.
module ActiveRecord
  module ConnectionAdapters
    class ConnectionHandler
      class ConnectionDescriptor # :nodoc:
        def initialize(name, primary = false)
          @name = name
          @primary = primary
        end

        def name
          primary_class? ? "ActiveRecord::Base" : @name
        end

        def primary_class?
          @primary
        end

        def current_preventing_writes
          ActiveRecord::Base.preventing_writes?(@name)
        end
      end

      def initialize
        @id = __native__(:Pool, :token)
      end

      def prevent_writes # :nodoc:
        ActiveSupport::IsolatedExecutionState[:active_record_prevent_writes]
      end

      def prevent_writes=(prevent_writes) # :nodoc:
        ActiveSupport::IsolatedExecutionState[:active_record_prevent_writes] = prevent_writes
      end

      def connection_pool_names # :nodoc:
        connection_pool_list.map { |pool| pool.connection_descriptor.name }.uniq
      end

      def connection_pool_list(role = nil)
        pools = __native__(:Pool, :reg_values, "pool").select { |pool| pool.handler_id == @id }
        role.nil? || role == :all ? pools : pools.select { |pool| pool.role == role }
      end
      alias :connection_pools :connection_pool_list

      def each_connection_pool(role = nil, &block) # :nodoc:
        connection_pool_list(role).each(&block)
      end

      def establish_connection(config, owner_name: Base, role: Base.current_role, shard: Base.current_shard, clobber: false)
        owner_name = determine_owner_name(owner_name, config)
        pool_config = resolve_pool_config(config, owner_name, role, shard)
        db_config = pool_config.db_config
        key = reg_key(pool_config.connection_descriptor.name, role, shard)
        existing = __native__(:Pool, :reg_get, key)

        # same database as before: keep the pool
        return existing if !clobber && existing && existing.db_config == db_config

        existing.disconnect! if existing
        pool = ConnectionPool.new(pool_config, @id)
        __native__(:Pool, :reg_put, key, pool)

        payload = {
          connection_name: pool_config.connection_descriptor.name,
          role: role,
          shard: shard,
          config: db_config.configuration_hash
        }
        ActiveSupport::Notifications.instrumenter.instrument("!connection.active_record", payload) { pool }
        pool
      end

      def active_connections?(role = nil)
        connection_pool_list(role).any? { |pool| pool.active_connection? }
      end

      def clear_active_connections!(role = nil)
        connection_pool_list(role).each do |pool|
          pool.release_connection
          pool.reset_query_cache!
        end
      end

      def clear_reloadable_connections!(role = nil)
        connection_pool_list(role).each(&:clear_reloadable_connections!)
      end

      def clear_all_connections!(role = nil)
        connection_pool_list(role).each(&:disconnect!)
      end

      def flush_idle_connections!(role = nil)
        connection_pool_list(role).each(&:flush!)
      end

      def retrieve_connection(connection_name, role: ActiveRecord::Base.current_role, shard: ActiveRecord::Base.current_shard) # :nodoc:
        pool = retrieve_connection_pool(connection_name, role: role, shard: shard, strict: true)
        pool.lease_connection
      end

      def connected?(connection_name, role: ActiveRecord::Base.current_role, shard: ActiveRecord::Base.current_shard)
        pool = retrieve_connection_pool(connection_name, role: role, shard: shard)
        pool && pool.connected?
      end

      def remove_connection_pool(connection_name, role: ActiveRecord::Base.current_role, shard: ActiveRecord::Base.current_shard)
        pool = __native__(:Pool, :reg_delete, reg_key(connection_name, role, shard))
        if pool
          pool.disconnect!
          pool.db_config
        end
      end

      def retrieve_connection_pool(connection_name, role: ActiveRecord::Base.current_role, shard: ActiveRecord::Base.current_shard, strict: false)
        pool = __native__(:Pool, :reg_get, reg_key(connection_name, role, shard))

        if strict && !pool
          selector = [
            ("'#{shard}' shard" unless shard == ActiveRecord::Base.default_shard),
            ("'#{role}' role" unless role == ActiveRecord::Base.default_role),
          ].compact.join(" and ")

          selector = [
            (connection_name unless connection_name == "ActiveRecord::Base"),
            selector.presence,
          ].compact.join(" with ")

          selector = " for #{selector}" if selector.present?

          message = "No database connection defined#{selector}."

          raise ConnectionNotDefined.new(message, connection_name: connection_name, shard: shard, role: role)
        end

        pool
      end

      private
        def reg_key(connection_name, role, shard)
          ["pool", @id, connection_name.to_s, role, shard]
        end

        def resolve_pool_config(config, connection_name, role, shard)
          db_config = Base.configurations.resolve(config)
          db_config.validate!
          raise(AdapterNotSpecified, "database configuration does not specify adapter") unless db_config.adapter
          ConnectionAdapters::PoolConfig.new(connection_name, db_config, role, shard)
        end

        def determine_owner_name(owner_name, config)
          if owner_name.is_a?(String) || owner_name.is_a?(Symbol)
            ConnectionDescriptor.new(owner_name.to_s)
          elsif config.is_a?(Symbol)
            ConnectionDescriptor.new(config.to_s)
          else
            owner_name
          end
        end
    end
  end
end
