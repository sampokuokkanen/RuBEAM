# Corundum: shared, changing state behind a handle (see Corundum::Holder): its
# subscriptions and channels hold the connection, and change it.
require "corundum/holder"

module ActionCable
  module Connection
    class Base
      include Corundum::Holder
    end
  end
end
