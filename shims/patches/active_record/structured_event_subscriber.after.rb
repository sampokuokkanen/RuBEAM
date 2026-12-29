# RuBEAM: see active_support/structured_event_subscriber.after.rb. (Rails
# builds the payload of a query's debug event for every query, and the reporter
# drops it when no subscriber takes it.)
module ActiveRecord
  class StructuredEventSubscriber
    EMITS = { "sql.active_record" => "active_record.sql" }.freeze
    EMITS_BY = self
  end
end
