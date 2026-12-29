# RuBEAM: `perform(*arguments)` passes the last Hash as keywords when it's marked as
# them. Here the job knows whether it is (see base.after.rb).
module ActiveJob
  module Execution
    private
      def _perform_job
        run_callbacks :perform do
          keywords = arguments.last
          if __passed_keywords? && keywords.is_a?(Hash)
            perform(*arguments[0...-1], **keywords)
          else
            perform(*arguments)
          end
        end
      end
  end
end
