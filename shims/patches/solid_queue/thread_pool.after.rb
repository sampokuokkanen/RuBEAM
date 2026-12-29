# RuBEAM: a job's thread finds the claim it's to run by its id, as the record is of the
# thread that polls. It's posted to the pool itself: Concurrent::Promises isn't here,
# and nobody asks for the promise.
module SolidQueue
  class ThreadPool
    Claimed = Struct.new(:id) do
      # (Not found, it's no longer this worker's. When it can't be looked up, the claim would
      # stay with a worker that lives and doesn't run it: the worker stops, which gives its
      # claims back, and is replaced.)
      def perform
        claim.perform
      end

      private
        def claim
          SolidQueue::ClaimedExecution.find(id)
        rescue ActiveRecord::RecordNotFound
          raise
        rescue => error
          raise Processes::UnrecoverableError, "claimed execution #{id} couldn't be read: #{error.message} (#{error.class})"
        end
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
