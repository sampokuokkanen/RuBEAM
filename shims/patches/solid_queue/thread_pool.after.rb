# RuBEAM: a job's thread finds the claim it's to run by its id, as the record is of the
# thread that polls. It's posted to the pool itself: Concurrent::Promises isn't here,
# and nobody asks for the promise.
module SolidQueue
  class ThreadPool
    Claimed = Struct.new(:id) do
      def perform = SolidQueue::ClaimedExecution.find(id).perform
    end

    private
      def schedule(execution)
        claimed = Claimed.new(execution.id)

        executor.post do
          perform_execution(claimed)
        rescue => error
          # Raised outside perform_execution's own rescue, such as when restoring
          # capacity or waking up the worker
          handle_unrecoverable_error(error)
          handle_thread_error(error)
        end
      end
  end
end
