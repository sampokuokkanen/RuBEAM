
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
require "rubeam/holder"

module ActiveRecord
  module ConnectionAdapters
    class AbstractAdapter
      include RuBEAM::Holder

      # Would expire, lease and clean! leave it as it is? (ConnectionPool#checkin)
      def __as_leased?
        return false if !@owner || !@__no_lease_callbacks || @raw_connection_dirty || !@unfinalized_intents.empty? || !@transaction_manager.lazy_transactions_enabled?

        # (as clean! leaves it: what checks a connection before use does so again)
        @verified = nil
        true
      end

      alias_method :__rails_clean!, :clean!

      # Without callbacks there's no need of their machinery (1.5 us a request). Whether
      # there are any is asked once a lease: it's 0.9 us, and __as_leased? wants it for each query.
      def clean! # :nodoc:
        @__no_lease_callbacks = self.class.__no_lease_callbacks?
        return __rails_clean! unless @__no_lease_callbacks

        @raw_connection_dirty = false
        @verified = nil
        self
      end

      def self.__no_lease_callbacks? # :nodoc:
        none = __native__(:Facts, :get, :no_lease_callbacks, self)
        return none unless :__missing__ == none
        none = _checkout_callbacks.empty? && _checkin_callbacks.empty?
        __native__(:Facts, :keep, :no_lease_callbacks, self, none)
        none
      end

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
