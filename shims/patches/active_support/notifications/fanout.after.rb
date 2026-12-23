# Corundum: a group's start keeps state in the group (a timed group's start
# time, an event-object group's Event) for its finish. With values, the block
# given to iterate_guarding_exceptions changed a copy, and finish saw none of
# it: an event-object subscriber crashed on a nil event. The started groups
# are kept.
module ActiveSupport
  module Notifications
    class Fanout
      class Handle
        def start
          ensure_state! :initialized
          @state = :started

          exceptions = nil
          @groups = @groups.map do |group|
            begin
              group.start(@name, @id, @payload)
            rescue Exception => e
              (exceptions ||= []) << e
            end
            group
          end
          __corundum_raise_guarded(exceptions) if exceptions
        end

        # (Corundum) the payload the event finishes with: the adapter fills
        # in its own copy after the query started
        def payload=(payload)
          @payload = payload
        end

        def __corundum_raise_guarded(exceptions)
          exceptions = exceptions.flat_map do |exception|
            exception.is_a?(InstrumentationSubscriberError) ? exception.exceptions : [exception]
          end
          if exceptions.size == 1
            raise exceptions.first
          else
            raise InstrumentationSubscriberError.new(exceptions), cause: exceptions.first
          end
        end
      end
    end
  end
end

# Corundum: Fanout#start pushed the handle onto the stack in the execution
# state through a local (`handle_stack = (state[:k] ||= []); handle_stack << h`),
# which changes a copy here: #finish popped nil (Instrumenter#start/#finish, the
# non-block API, raised NoMethodError). The stack is stored back, with the
# handle once started (it's a value: the started one is the one to finish).
module ActiveSupport
  module Notifications
    class Fanout
      def start(name, id, payload)
        handle = build_handle(name, id, payload)
        handle.start
        IsolatedExecutionState[:_fanout_handle_stack] = (IsolatedExecutionState[:_fanout_handle_stack] || []) + [handle]
        nil
      end

      def finish(name, id, payload, listeners = nil)
        handle_stack = IsolatedExecutionState[:_fanout_handle_stack]
        handle = handle_stack.pop
        IsolatedExecutionState[:_fanout_handle_stack] = handle_stack
        handle.finish_with_values(name, id, payload)
      end
    end
  end
end

# Corundum: Instrumenter#instrument's block form without a Handle and an
# object per group (and their guarded iterations, nested): what a built-in
# group keeps between start and finish (an Event, a start time) is handed
# back to the instrumenter, and finish gets the payload as the block left it
# (a Handle kept a copy from before it: `payload[:status] = …` in the block
# was lost). Groups of any other class go through a Handle as before.
module ActiveSupport
  module Notifications
    class Fanout
      CORUNDUM_PLAIN_GROUPS = [EventObjectGroup, EventedGroup, MonotonicTimedGroup, TimedGroup].freeze

      # [[group class, listeners, its state]], or nil for a Handle
      def __corundum_start(name, id, payload)
        groups = groups_for(name)
        return nil unless groups.each_key.all? { |k| CORUNDUM_PLAIN_GROUPS.include?(k) }

        exceptions = nil
        started = groups.map do |klass, listeners|
          [klass, listeners, __corundum_group_start(klass, listeners, name, id, payload)]
        rescue Exception => e
          (exceptions ||= []) << e
          [klass, listeners, nil]
        end
        __corundum_raise_all(exceptions) if exceptions
        started
      end

      def __corundum_finish(started, name, id, payload)
        iterate_guarding_exceptions(started) do |entry|
          klass, listeners, state = entry
          __corundum_group_finish(klass, listeners, state, name, id, payload)
        end
      end

      private
        def __corundum_group_start(klass, listeners, name, id, payload)
          if klass == EventObjectGroup
            event = ActiveSupport::Notifications::Event.new(name, nil, nil, id, nil)
            event.start!
            event
          elsif klass == EventedGroup
            iterate_guarding_exceptions(listeners) { |s| s.start(name, id, payload) }
            nil
          elsif klass == MonotonicTimedGroup
            Process.clock_gettime(Process::CLOCK_MONOTONIC)
          else
            Time.now
          end
        end

        def __corundum_group_finish(klass, listeners, state, name, id, payload)
          if klass == EventObjectGroup
            event = state
            event.payload = payload
            event.finish!
            iterate_guarding_exceptions(listeners) { |s| s.call(event) }
          elsif klass == EventedGroup
            iterate_guarding_exceptions(listeners) { |s| s.finish(name, id, payload) }
          else
            stop = klass == MonotonicTimedGroup ? Process.clock_gettime(Process::CLOCK_MONOTONIC) : Time.now
            iterate_guarding_exceptions(listeners) { |s| s.call(name, state, stop, id, payload) }
          end
        end

        def __corundum_raise_all(exceptions)
          exceptions = exceptions.flat_map do |exception|
            exception.is_a?(InstrumentationSubscriberError) ? exception.exceptions : [exception]
          end
          if exceptions.size == 1
            raise exceptions.first
          else
            raise InstrumentationSubscriberError.new(exceptions), cause: exceptions.first
          end
        end
    end
  end
end

# Corundum: Fanout keeps what groups_for worked out (below), until a setting
# it depends on changes: its own subscriptions here, the rest where they change
# (logger.after.rb, active_support/logger_thread_safe_level.after.rb,
# event_reporter.after.rb, …).
module ActiveSupport
  module Notifications
    class Fanout
      alias_method :__rails_fanout_initialize, :initialize

      def initialize
        __rails_fanout_initialize
        @__corundum_heard = Concurrent::Map.new
      end

      alias_method :__rails_clear_cache, :clear_cache

      def clear_cache(key = nil) # :nodoc:
        __native__(:Notify, :bump)
        __rails_clear_cache(key)
      end
    end
  end
end

# Corundum: groups_for leaves out a subscriber whose event nobody would hear
# (active_support/structured_event_subscriber.after.rb).
module ActiveSupport
  module Notifications
    class Fanout
      def groups_for(name) # :nodoc:
        # (Corundum) kept by name and settings version: working it out asks
        # every silenceable subscriber, ~10 us an event (Corundum::Native::Notify)
        return __corundum_heard_groups(name) if __native__(:Notify, :local?)

        version = __native__(:Notify, :version)
        kept = @__corundum_heard[name]
        return kept[1] if kept && kept[0] == version

        __native__(:Notify, :begin_answer)
        groups = __corundum_heard_groups(name)
        @__corundum_heard[name] = [version, groups] unless __native__(:Notify, :tainted?)
        groups
      end

      # Rails' own subscribers, whose silenced? reads only settings that bump
      # Native::Notify's version or mark the process (a logger's level, the
      # event reporter's subscribers and debug mode, EXPLAIN collecting)
      CORUNDUM_KNOWN_SILENCERS = %w[ActiveSupport::LogSubscriber ActiveSupport::StructuredEventSubscriber
                                    ActionView::StructuredEventSubscriber::Start ActiveRecord::ExplainRegistry::Subscriber].freeze

      def __corundum_known_silencer?(subscription) # :nodoc:
        subscriber = subscription.respond_to?(:delegate) ? subscription.delegate : subscription
        subscriber.class.ancestors.any? { |a| CORUNDUM_KNOWN_SILENCERS.include?(a.name) }
      end

      def __corundum_heard_groups(name) # :nodoc:
        silenceable_groups, groups = @groups_for.compute_if_absent(name) do
          listeners = all_listeners_for(name)
          listeners.partition(&:silenceable).map { |l| group_listeners(l) }
        end

        silenceable_groups.each do |group_class, subscriptions|
          # (Corundum: a subscriber whose silenced? is its own may read anything:
          # its answer is asked each time, as in Rails)
          subscriptions.each { |s| __native__(:Notify, :taint) unless __corundum_known_silencer?(s) }
          active = subscriptions.reject { |s| s.silenced?(name) || (s.respond_to?(:__unheard?) && s.__unheard?(name)) }
          next if active.empty?

          base = groups[group_class]
          groups = groups.merge(group_class => base ? base + active : active)
        end

        groups
      end
    end
  end
end
