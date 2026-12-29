# RuBEAM: a job's `arguments` are a value, so the lock is recorded by assigning them, where
# the gem writes into the Hash its reader returned.
module SolidQueue
  class Job
    module ConcurrencyControls
      private
        def record_concurrency_lock(semaphore_id:, limit: nil)
          update_column :arguments, arguments.merge(CONCURRENCY_LOCK_KEY => { "semaphore_id" => semaphore_id, "limit" => limit })
          true
        end
    end
  end
end
