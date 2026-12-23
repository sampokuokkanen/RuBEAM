# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# connection's list, which a channel removes itself from.
require "corundum/holder"

module ActionCable
  module Connection
    class Subscriptions
      include Corundum::Holder
    end
  end
end
