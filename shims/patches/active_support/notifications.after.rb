
# Corundum: the registry is a value; store it back after adding to it. One
# instrumenter per process, for the notifier it was made for (comparing it with
# the shared one is a pointer comparison; as a hash key it'd be hashed whole).
module ActiveSupport
  module Notifications
    class << self
      def instrumenter
        current = notifier
        made_for, found = ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry]
        return found if found && made_for == current

        created = Instrumenter.new(current)
        ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry] = [current, created]
        created
      end
    end
  end
end

# Corundum: an instrumenter made for the global notifier reads it when it
# instruments. It kept the notifier it was given, which here is a copy: an
# adapter's instrumenter, made when the connection opened, never saw a
# subscription made later (Notifications.subscribe changes the module's
# notifier). In Ruby both are the same object.
module ActiveSupport
  module Notifications
    class Instrumenter
      alias_method :__rails_initialize, :initialize

      def initialize(notifier)
        __rails_initialize(notifier)
        @__global = notifier.equal?(ActiveSupport::Notifications.notifier)
      end

      # (the global notifier's built-in groups: Fanout#__corundum_start)
      def instrument(name, payload = {})
        notifier = __corundum_notifier
        started = notifier.__corundum_start(name, @id, payload) if notifier.is_a?(Fanout)
        if started
          begin
            yield payload if block_given?
          rescue Exception => e
            payload[:exception] = [e.class.name, e.message]
            payload[:exception_object] = e
            raise e
          ensure
            notifier.__corundum_finish(started, name, @id, payload)
          end
        else
          __corundum_instrument_handle(name, payload) { |pl| yield pl if block_given? }
        end
      end

      def __corundum_instrument_handle(name, payload)
        handle = build_handle(name, payload)
        handle.start
        begin
          yield payload if block_given?
        rescue Exception => e
          payload[:exception] = [e.class.name, e.message]
          payload[:exception_object] = e
          raise e
        ensure
          handle.finish
        end
      end

      def build_handle(name, payload)
        __corundum_notifier.build_handle(name, @id, payload)
      end

      def start(name, payload)
        __corundum_notifier.start name, @id, payload
      end

      def finish(name, payload)
        __corundum_notifier.finish name, @id, payload
      end

      def finish_with_state(listeners_state, name, payload)
        __corundum_notifier.finish name, @id, payload, listeners_state
      end

      private
        def __corundum_notifier
          @__global ? ActiveSupport::Notifications.notifier : @notifier
        end
    end
  end
end
