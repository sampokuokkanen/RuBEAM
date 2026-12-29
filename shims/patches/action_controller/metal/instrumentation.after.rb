# RuBEAM: Rails runs the action in a block given to `instrument`, which adds to the event
# there. What a block did is lost here when it raises: the event of an action that failed had
# neither its status, nor its database time, nor what the app's append_info_to_payload adds.
# The event is opened and closed around the action instead, with no block.
module ActionController
  module Instrumentation
    private
      def process_action(*)
        ActiveSupport::ExecutionContext[:controller] = self

        request = self.request
        payload = {
          controller: self.class.__kept_name,
          action: action_name,
          request: request,
          params: request.filtered_parameters,
          headers: request.headers,
          format: request.format.ref,
          method: request.request_method,
          path: request.filtered_path
        }

        ActiveSupport::Notifications.instrument("start_processing.action_controller", payload)

        event = ActiveSupport::Notifications.__rubeam_event("process_action.action_controller", payload)
        failed = nil
        begin
          result = super
        rescue Exception => e
          failed = e
        end
        if failed
          payload[:status] = ActionDispatch::ExceptionWrapper.status_code_for_exception(failed.class.name) if StandardError === failed
        else
          payload[:response] = response
          payload[:status] = response.status
        end
        append_info_to_payload(payload)
        if failed
          payload[:exception] = [failed.class.name, failed.message]
          payload[:exception_object] = failed
        end
        ActiveSupport::Notifications.__rubeam_event_done(event, "process_action.action_controller", payload)
        raise failed if failed
        result
      end
  end
end
