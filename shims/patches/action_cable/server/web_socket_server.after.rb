# Corundum: shared, changing state behind a handle (see Corundum::Holder). A
# WebSocket's process has a server of its own, so its heartbeat is that one
# connection's; a request that won't become a WebSocket needs none. Unless the
# app has a `beat` or `transmit` of its own, no Ruby runs for it, and one process
# sends them for all (Corundum.Native.Heartbeat).
require "corundum/holder"

module ActionCable
  module Server
    class WebSocketServer
      include Corundum::Holder

      def call(env)
        setup_heartbeat_timer if __native__(:Cable, :here?)
        Socket.new(self, env).process
      end

      def setup_heartbeat_timer
        return if @heartbeat_timer

        connection = config.connection_class.call
        if %i[beat transmit].all? { |name| connection.instance_method(name).owner == ActionCable::Connection::Base }
          @heartbeat_timer = true
          __native__(:Cable, :heartbeat, Connections::BEAT_INTERVAL)
        else
          @heartbeat_timer = executor.timer(Connections::BEAT_INTERVAL) { server.each_connection(&:beat) }
        end
      end

      def event_loop = @event_loop ||= StreamEventLoop.new
      def worker_pool = @worker_pool ||= Worker.new(max_size: config.worker_pool_size)
    end
  end
end
