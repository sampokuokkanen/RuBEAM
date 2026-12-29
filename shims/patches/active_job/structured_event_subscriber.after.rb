# RuBEAM: see active_support/structured_event_subscriber.after.rb.
module ActiveJob
  class StructuredEventSubscriber
    EMITS = {
      "enqueue.active_job" => "active_job.enqueued",
      "enqueue_at.active_job" => "active_job.enqueued_at",
      "enqueue_all.active_job" => "active_job.bulk_enqueued",
      "perform_start.active_job" => "active_job.started",
      "perform.active_job" => "active_job.completed"
    }.freeze
    EMITS_BY = self
  end
end
