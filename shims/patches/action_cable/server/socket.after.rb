# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# connection and the WebSocket both hold it.
require "corundum/holder"

module ActionCable
  module Server
    class Socket
      include Corundum::Holder
    end
  end
end
