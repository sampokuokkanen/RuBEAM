# Corundum: no nio4r (a C extension). The loop reads the sockets of open
# WebSockets, which aren't supported yet (shims/websocket/driver.rb).
module ActionCable
  module Server
    class StreamEventLoop
      def initialize(...)
        raise NotImplementedError, "WebSocket connections aren't supported yet: ActionCable can broadcast, and run connections and channels given a socket object"
      end
    end
  end
end
