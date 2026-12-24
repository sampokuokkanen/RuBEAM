# Corundum: a task runs in the process that posts it: at once, or after the one
# that is running if the process is a WebSocket's (Corundum::Native::Cable). In
# Rails a pool of threads runs it a little later; here the connections, channels
# and subscribers it works on are that process's (see Corundum::Holder), and
# another one wouldn't have them.
module ActionCable
  module Server
    class ThreadedExecutor # :nodoc:
      class Timer
        def initialize(ref) = @ref = ref
        def shutdown = __native__(:Cable, :cancel, @ref)
      end

      def initialize(max_size: 10, name: "server")
        @name = name
      end

      def post(task = nil, &block)
        __native__(:Cable, :post, task || block)
      end

      def timer(interval, &block)
        ref = __native__(:Cable, :timer, interval.to_f, block)
        raise NotImplementedError, "ActionCable timers (periodically, heartbeats) run in a WebSocket's process, and this isn't one" unless ref

        Timer.new(ref)
      end

      def shutdown = true
      def shuttingdown? = false
    end
  end
end
