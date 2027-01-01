# RuBEAM: a notifier's Notification class is in its body (RuBEAM.Noticed), not made as it's inherited
module Noticed
  module NotificationMethods
    class_methods do
      def inherited(notifier)
        super
      end

      def notification_methods(&block)
        raise NotImplementedError, "notification_methods works in the body of a notifier's class: write class Notification there instead"
      end
    end
  end
end
