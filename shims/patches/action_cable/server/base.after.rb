# Corundum: shared, changing state behind a handle (see Corundum::Holder): each
# connection, channel and adapter holds the one server.
require "corundum/holder"

module ActionCable
  module Server
    class Base
      include Corundum::Holder
    end
  end
end
