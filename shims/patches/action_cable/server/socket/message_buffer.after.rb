# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActionCable
  module Server
    class Socket
      class MessageBuffer
        include Corundum::Holder
      end
    end
  end
end
