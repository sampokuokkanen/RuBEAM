# Corundum: a task runs in the process that posts it, before `post` returns. In
# Rails a pool of threads runs it a little later; here the connections, channels
# and subscribers it works on are that process's (see Corundum::Holder), and
# another one wouldn't have them.
module ActionCable
  module Server
    class ThreadedExecutor # :nodoc:
      def initialize(max_size: 10, name: "server")
        @name = name
      end

      def post(task = nil, &block)
        (task || block).call
        true
      end

      def timer(interval, &block)
        raise NotImplementedError, "ActionCable timers (periodically, heartbeats) aren't supported yet: they'd run in another process than the connection"
      end

      def shutdown = true
    end
  end
end
