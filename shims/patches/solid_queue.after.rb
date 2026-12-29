# RuBEAM: a gem's file is part of the program when something names its constant. These
# are found at run time by a name put together there: the adapter by `queue_adapter =
# :solid_queue`, a worker's pool by its type, a model by its association.
module SolidQueue
  FOUND_BY_NAME = [
    ActiveJob::QueueAdapters::SolidQueueAdapter, ThreadPool, Scheduler,
    Job, ReadyExecution, ScheduledExecution, ClaimedExecution, BlockedExecution, FailedExecution,
    RecurringExecution, RecurringTask, Semaphore, Pause, Process, Batch, BatchExecution, RecurringJob
  ].freeze
  private_constant :FOUND_BY_NAME
end
