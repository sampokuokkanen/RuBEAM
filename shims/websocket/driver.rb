# The websocket-driver gem, as far as asking whether a request wants a
# WebSocket. Speaking the protocol isn't supported yet.
module WebSocket
  class Driver
    def self.websocket?(env)
      env["REQUEST_METHOD"] == "GET" &&
        env["HTTP_CONNECTION"].to_s.downcase.split(/ *, */).include?("upgrade") &&
        env["HTTP_UPGRADE"].to_s.downcase == "websocket"
    end

    def self.rack(socket, options = {})
      raise NotImplementedError, "WebSocket connections aren't supported yet: ActionCable can broadcast, and run connections and channels given a socket object"
    end
  end
end
