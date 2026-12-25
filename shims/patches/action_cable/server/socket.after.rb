# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): the
# connection and the WebSocket both hold it.
require "rubeam/holder"

module ActionCable
  module Server
    class Socket
      include RuBEAM::Holder
    end
  end
end
