# RuBEAM: a job's `arguments` are a value: assigned with what changed, where the gem writes
# into the Hash its reader returned.
module SolidQueue
  class Job
    module Retryable
      def reset_execution_counters
        self.arguments = arguments.merge("executions" => 0, "exception_executions" => {})
        save!
      end
    end
  end
end
