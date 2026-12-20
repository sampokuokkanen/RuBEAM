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
