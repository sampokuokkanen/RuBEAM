# RuBEAM has no Ractor, so ActiveSupport::Ractors.main? is always true and
# the notifier is always the module's own: read it without asking (three
# calls an event).
module ActiveSupport
  module Notifications
    class << self
      def notifier
        @notifier
      end
    end
  end
end

# RuBEAM: the registry is a value; store it back after adding to it. One
# instrumenter per process, for the notifier it was made for (comparing it with
# the shared one is a pointer comparison; as a hash key it'd be hashed whole).
module ActiveSupport
  module Notifications
    class << self
      def instrumenter
        current = @notifier
        kept = __native__(:ExecutionState, :get, :active_support_notifications_registry)
        # (equal?, not ==: == on two Fanouts is a call that compares them whole)
        return kept[1] if kept && kept[0].equal?(current)

        created = Instrumenter.new(current)
        __native__(:ExecutionState, :put, :active_support_notifications_registry, [current, created])
        created
      end
    end
  end
end

module ActiveSupport
  module Notifications
    class NullInstrumenter
      # (a connection with `sql_notifications: false`: Instrumenter's is below)
      def __rubeam_open(_name, _payload) = nil # :nodoc:
    end
  end
end

# RuBEAM: an instrumenter made for the global notifier reads it when it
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

      # (the global notifier's built-in groups: Fanout#__rubeam_start)
      def instrument(name, payload = {})
        notifier = __rubeam_notifier
        started = notifier.__rubeam_start(name, @id, payload) if notifier.is_a?(Fanout)
        if started
          begin
            yield payload if block_given?
          rescue Exception => e
            payload[:exception] = [e.class.name, e.message]
            payload[:exception_object] = e
            raise e
          ensure
            notifier.__rubeam_finish(started, name, @id, payload)
          end
        else
          __rubeam_instrument_handle(name, payload) { |pl| yield pl if block_given? }
        end
      end

      # `instrument` for a caller that can't afford its block (a query): what
      # __rubeam_close needs, or nil when only `instrument` will do
      def __rubeam_open(name, payload) # :nodoc:
        notifier = __rubeam_notifier
        started = notifier.__rubeam_start(name, @id, payload) if notifier.is_a?(Fanout)
        started && [notifier, started]
      end

      def __rubeam_close(open, name, payload) # :nodoc:
        open[0].__rubeam_finish(open[1], name, @id, payload)
      end

      def __rubeam_instrument_handle(name, payload)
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
        __rubeam_notifier.build_handle(name, @id, payload)
      end

      def start(name, payload)
        __rubeam_notifier.start name, @id, payload
      end

      def finish(name, payload)
        __rubeam_notifier.finish name, @id, payload
      end

      def finish_with_state(listeners_state, name, payload)
        __rubeam_notifier.finish name, @id, payload, listeners_state
      end

      private
        def __rubeam_notifier
          @__global ? ActiveSupport::Notifications.notifier : @notifier
        end
    end
  end
end

# RuBEAM: `instrument` in two halves, for a caller whose changes to the payload must last when
# what's between them raises: nil when nobody listens, else what __rubeam_event_done needs.
module ActiveSupport
  module Notifications
    class << self
      def __rubeam_event(name, payload) # :nodoc:
        return unless notifier.listening?(name)

        instrumenter = self.instrumenter
        open = instrumenter.__rubeam_open(name, payload)
        return [instrumenter, open, nil] if open

        handle = instrumenter.build_handle(name, payload)
        handle.start
        [instrumenter, nil, handle]
      end

      def __rubeam_event_done(event, name, payload) # :nodoc:
        return unless event

        instrumenter, open, handle = event
        if open
          instrumenter.__rubeam_close(open, name, payload)
        else
          handle.payload = payload
          handle.finish
        end
      end
    end
  end
end
