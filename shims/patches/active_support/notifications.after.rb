
# Corundum: the registry is a value; store it back after adding to it. One
# instrumenter per process, for the notifier it was made for (comparing it with
# the shared one is a pointer comparison; as a hash key it'd be hashed whole).
module ActiveSupport
  module Notifications
    class << self
      def instrumenter
        current = notifier
        made_for, found = ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry]
        return found if found && made_for == current

        created = Instrumenter.new(current)
        ActiveSupport::IsolatedExecutionState[:active_support_notifications_registry] = [current, created]
        created
      end
    end
  end
end
