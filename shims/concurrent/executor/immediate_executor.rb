# Runs each task as it's posted.
module Concurrent
  class ImmediateExecutor
    def initialize = @running = true

    def post(*args)
      return false unless @running

      yield(*args)
      true
    end

    def <<(task)
      post(&task)
      self
    end

    def running? = @running
    def shuttingdown? = false
    def shutdown? = !@running
    def wait_for_termination(timeout = nil) = true

    def shutdown
      @running = false
      true
    end

    alias kill shutdown
  end
end
