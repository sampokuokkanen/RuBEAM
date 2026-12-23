# A block run every so often on a thread of its own: not here, for the same
# reason as Concurrent::ThreadPoolExecutor.
module Concurrent
  class TimerTask
    def initialize(**options, &block)
      raise NotImplementedError, "Concurrent::TimerTask: a task on another thread would change copies. Loop with sleep in a Thread.new of your own"
    end
  end
end
