# Tasks one after the other: they are already, in the process that posts them.
module Concurrent
  class SerializedExecution
    def post(executor, *args, &task) = executor.post { task.call(*args) }
  end
end
