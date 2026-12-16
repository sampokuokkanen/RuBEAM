# frozen_string_literal: true

# Corundum: what a pool is for (database, role, shard, owner). Immutable; the
# pool's connections are kept by Corundum.Native.Pool under `key`.
module ActiveRecord
  module ConnectionAdapters
    class PoolConfig # :nodoc:
      attr_reader :db_config, :role, :shard, :connection_descriptor, :key

      class << self
        def discard_pools!
        end

        def disconnect_all!
          __native__(:Pool, :reg_values, "pool").each(&:disconnect!)
        end
      end

      def initialize(connection_class, db_config, role, shard)
        @connection_descriptor =
          if connection_class.is_a?(ConnectionHandler::ConnectionDescriptor)
            connection_class
          else
            ConnectionHandler::ConnectionDescriptor.new(connection_class.name, connection_class.primary_class?)
          end
        @db_config = db_config
        @role = role
        @shard = shard
        @key = __native__(:Pool, :token)
      end

      # asked of the database once for the pool
      def server_version(connection)
        id = ["server_version", key]
        found = __native__(:Pool, :reg_get, id)
        return found if found
        __native__(:Pool, :reg_put, id, connection.get_database_version)
      end

      def pool = ConnectionPool.new(self)
    end
  end
end
