# Corundum: ActiveJob keeps a job's arguments as an array, whose last Hash is
# marked as keywords (Hash.ruby2_keywords_hash) when it was passed as them, and
# `perform(*arguments)` turns it back. A Hash is a value here, with no mark: it's
# passed as keywords when perform takes some and has its positional ones without it.
module ActiveJob
  module Execution
    private
      def _perform_job
        run_callbacks :perform do
          keywords = arguments.last
          if keywords.is_a?(Hash) && keywords.keys.all?(Symbol) && __keywords_for_perform?(arguments.size - 1)
            perform(*arguments[0...-1], **keywords)
          else
            perform(*arguments)
          end
        end
      end

      def __keywords_for_perform?(given)
        parameters = method(:perform).parameters
        parameters.any? { |kind, _| kind == :key || kind == :keyreq || kind == :keyrest } &&
          given >= parameters.count { |kind, _| kind == :req }
      end
  end
end
