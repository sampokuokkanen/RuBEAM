# A pool of threads: not here. A block run on another thread works on copies of
# what it closed over, so what tasks do to shared objects would be lost.
module Concurrent
  class ThreadPoolExecutor
    def initialize(**options)
      raise NotImplementedError, "Concurrent::ThreadPoolExecutor: a task on another thread would change copies. Run it in place, or use Thread.new and take its value"
    end
  end
end
