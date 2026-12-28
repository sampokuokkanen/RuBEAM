
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
require "rubeam/holder"

module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      include RuBEAM::Holder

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

module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      # Asked two or three times a query. Rails makes an empty Set for each thread
      # to look in; `unprepared_statement` above makes one when it's needed.
      def prepared_statements?
        return @prepared_statements unless @prepared_statements

        disabled = ActiveSupport::IsolatedExecutionState[:active_record_prepared_statements_disabled_cache]
        disabled.nil? || !disabled.include?(object_id)
      end
      alias_method :prepared_statements, :prepared_statements?
    end
  end
end
