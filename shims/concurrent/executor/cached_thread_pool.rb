require "concurrent/executor/thread_pool_executor"

module Concurrent
  class CachedThreadPool < ThreadPoolExecutor
    def initialize(opts = {}) = super(opts.merge(min_threads: 0, max_threads: DEFAULT_MAX_POOL_SIZE, max_queue: 0))
  end
end
