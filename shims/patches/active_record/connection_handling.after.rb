# RuBEAM: each query asks for its model's pool, by the handler, the name, the role
# and the shard. With no `connected_to` in force and no handler of the thread's own, it
# follows from class-level settings: kept until one changes (RuBEAM.Native.Facts), or
# a pool is made or removed (RuBEAM.Native.Pool).
module ActiveRecord
  module ConnectionHandling
    alias_method :__rails_connection_pool, :connection_pool

    def connection_pool
      state = ActiveSupport::IsolatedExecutionState
      stack = state[:active_record_connected_to_stack]
      return __rails_connection_pool if (stack && !stack.empty?) || state[:active_record_connection_handler]

      pool = __native__(:Facts, :get, :pool, self)
      if :__missing__ == pool
        found = __rails_connection_pool
        plain = __rails_own?(:connection_handler, :connection_specification_name, :current_role, :current_shard)
        pool = __native__(:Facts, :keep, :pool, self, plain && found)
      end
      pool || __rails_connection_pool
    end
  end
end
