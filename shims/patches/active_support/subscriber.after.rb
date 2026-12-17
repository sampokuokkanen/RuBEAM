
# Corundum: the subscription a subscriber keeps for each pattern holds the
# subscriber it calls: a copy here, with all the earlier ones in it, doubling
# each time. The one that's called doesn't need them.
module ActiveSupport
  class Subscriber
    attr_writer :patterns # :nodoc:

    class << self
      private
        def add_event_subscriber(event) # :doc:
          return if invalid_event?(event)

          pattern = prepare_pattern(event)
          return if pattern_subscribed?(pattern)

          if pattern.instance_of?(String) && (dot = pattern.index("."))
            @event_method_names = (@event_method_names || {}).merge(pattern => pattern[0, dot].to_sym).freeze
          end

          called = @subscriber.dup
          called.patterns = {}
          subscription = notifier.subscribe(pattern, called)
          kept = @subscriber
          kept.patterns = kept.patterns.merge(pattern => subscription)
          @subscriber = kept
        end
    end
  end
end
