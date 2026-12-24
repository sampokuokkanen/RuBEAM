# Corundum: jobs run in the WebSocket's process, in order (see threaded_executor.rb),
# not on a pool of threads.
module ActionCable
  module Server
    class Worker
      def initialize(max_size: 5)
        @executor = ThreadedExecutor.new(max_size: max_size)
      end
    end
  end
end
