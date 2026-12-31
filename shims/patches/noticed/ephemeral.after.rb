# RuBEAM: as in notification_methods.after.rb
module Noticed
  class Ephemeral
    def self.inherited(notifier)
      super
    end

    def self.notification_methods(&block)
      raise NotImplementedError, "notification_methods works in the body of a notifier's class: write class Notification there instead"
    end
  end
end
