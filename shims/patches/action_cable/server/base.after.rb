# Corundum: shared, changing state behind a handle (see Corundum::Holder): each
# connection, channel and adapter holds the one server.
#
# That state is one process's. A WebSocket's process makes what it needs of it
# the first time it's asked for, and its connection is the only one it knows;
# what concerns every connection is sent to every WebSocket
# (Corundum::Native::Cable).
require "corundum/holder"

module ActionCable
  module Server
    class Base
      include Corundum::Holder

      def config = @config || self.class.config
      def mutex = @mutex ||= Monitor.new
      def remote_connections = @remote_connections ||= RemoteConnections.new(self)
      def websocket_server = @websocket_server ||= config.websocket_server.call(self)
      def executor = @executor ||= config.executor.call(self)
      def pubsub = @pubsub ||= config.pubsub_adapter.new(self)

      def restart
        __native__(:Cable, :everyone, "restart")
        nil
      end

      def open_connections_statistics
        raise NotImplementedError, "ActionCable: open_connections_statistics isn't supported: each WebSocket's process knows its own connection only"
      end
    end
  end
end
