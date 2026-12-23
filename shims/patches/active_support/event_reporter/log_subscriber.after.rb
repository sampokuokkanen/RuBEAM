# Corundum: a log level with a condition (`event_log_level :fragment_cache,
# :info, if: -> { … }`) is decided each time: an answer that asked one isn't
# kept (Corundum::Native::Notify, active_support/notifications/fanout.after.rb).
module ActiveSupport
  class EventReporter
    class LogSubscriber
      private

      def log_level_satisfied?(event_method)
        predicate = LOG_LEVEL_PREDICATES[log_levels[event_method]]
        return false unless predicate

        condition = log_conditions[event_method]
        if condition
          __native__(:Notify, :taint)
          return false unless condition.call
        end

        logger.public_send(predicate)
      end
    end
  end
end
