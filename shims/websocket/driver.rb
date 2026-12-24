# The websocket-driver gem, as far as asking whether a request wants a
# WebSocket. Action Cable speaks the protocol through Bandit instead (Corundum::Native::Cable).
module WebSocket
  class Driver
    def self.websocket?(env)
      env["REQUEST_METHOD"] == "GET" &&
        env["HTTP_CONNECTION"].to_s.downcase.split(/ *, */).include?("upgrade") &&
        env["HTTP_UPGRADE"].to_s.downcase == "websocket"
    end

    def self.rack(socket, options = {})
      raise NotImplementedError, "WebSocket::Driver isn't supported: use Action Cable, which has its own WebSockets here"
    end
  end
end
