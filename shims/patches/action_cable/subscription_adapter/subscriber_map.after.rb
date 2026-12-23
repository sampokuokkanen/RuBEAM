# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# adapter's subscribers, changed under its lock.
require "corundum/holder"

module ActionCable
  module SubscriptionAdapter
    class SubscriberMap
      include Corundum::Holder
    end
  end
end
