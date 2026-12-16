# frozen_string_literal: true

# Corundum: ActiveSupport::ForkTracker without the Process._fork hook. The BEAM
# doesn't fork, so after_fork callbacks never run.
module ActiveSupport
  module ForkTracker # :nodoc:
    class << self
      def after_fork_callback
      end

      def hook!
      end

      def after_fork(&block)
        block
      end

      def unregister(callback)
      end
    end
  end
end
