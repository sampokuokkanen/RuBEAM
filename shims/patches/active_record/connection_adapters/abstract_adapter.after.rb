
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      include Corundum::Holder

      # (the pool takes the connection's state with it, so it's removed last)
      def throw_away!
        disconnect!
        pool.remove self
      end
    end
  end
end

module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      # (the set of adapters is a value: the changed one is stored)
      def unprepared_statement
        return yield unless @prepared_statements

        key = :active_record_prepared_statements_disabled_cache
        was = ActiveSupport::IsolatedExecutionState[key]

        begin
          ActiveSupport::IsolatedExecutionState[key] = (was || Set.new) | [object_id]
          yield
        ensure
          ActiveSupport::IsolatedExecutionState[key] = was
        end
      end
    end
  end
end
