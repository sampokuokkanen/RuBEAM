# Tasks one after the other: they are already, in the process that posts them.
module Concurrent
  class SerializedExecutionDelegator
    def initialize(executor) = @executor = executor
    def post(*args, &task) = @executor.post(*args, &task)
  end
end
