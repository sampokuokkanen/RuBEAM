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
