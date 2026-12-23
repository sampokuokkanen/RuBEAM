# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# server's one adapter, with everyone's subscriptions.
require "corundum/holder"

module ActionCable
  module SubscriptionAdapter
    class Base
      include Corundum::Holder
    end
  end
end
