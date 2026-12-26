require "concurrent/executor/thread_pool_executor"

module Concurrent
  class FixedThreadPool < ThreadPoolExecutor
    def initialize(num_threads, opts = {})
      raise ArgumentError, "number of threads must be greater than zero" if num_threads.to_i < 1
      super({ max_queue: 0 }.merge(opts).merge(min_threads: num_threads, max_threads: num_threads))
    end
  end
end
