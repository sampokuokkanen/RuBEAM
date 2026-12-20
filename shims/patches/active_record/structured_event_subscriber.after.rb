# Corundum: the payload of a query's debug event is built only when some event
# reporter subscriber would take it, as ActionController's subscriber does for
# its events with `emitting?`. Rails builds it for every query and the reporter
# then drops it when no subscriber consumes it (the log subscriber has no
# logger, or a level above debug): 7 of the 10 µs this subscriber took a query.
# (Prepended: a method defined on the class itself would be subscribed to as
# an event by Subscriber.method_added.)
module ActiveRecord
  class StructuredEventSubscriber
    module CorundumOnlyWhenEmitting # :nodoc:
      def sql(event)
        super if emitting?("active_record.sql")
      end
    end
    prepend CorundumOnlyWhenEmitting
  end
end
