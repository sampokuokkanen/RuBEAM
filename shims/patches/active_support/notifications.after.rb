
# Corundum: the registry is a value; store it back after adding to it.
module ActiveSupport
  module Notifications
    class << self
      def instrumenter
        reg = ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry] || {}
        found = reg[notifier]
        return found if found

        created = Instrumenter.new(notifier)
        reg[notifier] = created
        ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry] = reg
        created
      end
    end
  end
end
