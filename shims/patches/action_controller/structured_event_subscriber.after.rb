# RuBEAM: see active_support/structured_event_subscriber.after.rb.
module ActionController
  class StructuredEventSubscriber
    EMITS = {
      "start_processing.action_controller" => "action_controller.request_started",
      "process_action.action_controller" => "action_controller.request_completed"
    }.freeze
    EMITS_BY = self
  end
end
