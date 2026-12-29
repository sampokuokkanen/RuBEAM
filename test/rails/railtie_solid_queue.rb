# Solid Queue: jobs kept in the database, run by a worker that polls for them, here a
# thread of this process (its async mode). Jobs that run, wait, fail and take turns,
# and one that was waiting when the workers were stopped.
ENV["RAILS_ENV"] = "test"
DB = "/tmp/rubeam-solid-queue-#{Process.pid}.sqlite3"
at_exit { ["", "-wal", "-shm", "-journal"].each { |s| File.delete(DB + s) if File.exist?(DB + s) } }
ENV["DATABASE_URL"] = "sqlite3:#{DB}?max_connections=10&timeout=5000"
require_relative "queue_app/config/environment"

ActiveRecord::Base.establish_connection
ActiveRecord::Schema.verbose = false
require_relative "queue_app/db/queue_schema"
ActiveRecord::Schema.define { create_table(:notes) { |t| t.string :text } }

class Note < ActiveRecord::Base; end

class NoteJob < ActiveJob::Base
  def perform(text) = Note.create!(text: text)
end

class FailJob < ActiveJob::Base
  def perform(text) = raise(ArgumentError, "no #{text}")
end

class RetryJob < ActiveJob::Base
  retry_on ArgumentError, wait: 0.1, attempts: 3
  def perform = executions < 3 ? raise(ArgumentError, "again") : Note.create!(text: "run #{executions}")
end

class TurnJob < ActiveJob::Base
  limits_concurrency to: 1, key: ->(room, _) { room }
  def perform(room, n) = (Note.create!(text: "#{room} #{n} starts"); sleep 0.05; Note.create!(text: "#{room} #{n} ends"))
end

def wait_for(what, seconds = 20)
  from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  until yield
    return puts("gave up waiting for #{what}") if Process.clock_gettime(Process::CLOCK_MONOTONIC) - from > seconds
    sleep 0.02
  end
end
def notes = Note.order(:id).pluck(:text).tap { Note.delete_all }
def counts = [SolidQueue::Job, SolidQueue::ReadyExecution, SolidQueue::ScheduledExecution, SolidQueue::ClaimedExecution, SolidQueue::BlockedExecution, SolidQueue::FailedExecution].to_h { |c| [c.name.demodulize, c.count] }
def start = SolidQueue::Supervisor.start(mode: :async, standalone: false, workers: [{ queues: "*", threads: 3, polling_interval: 0.05 }], dispatchers: [{ polling_interval: 0.1, batch_size: 100 }], skip_recurring: true)

puts "== kept until there is a worker"
job = NoteJob.perform_later("first")
p job.provider_job_id, job.successfully_enqueued?
NoteJob.set(wait: 1.hour).perform_later("much later")
p counts
p SolidQueue::Job.order(:id).map { |j| [j.class_name, j.queue_name, j.status, j.arguments["arguments"]] }

puts "== a worker"
supervisor = start
wait_for("the first") { Note.count == 1 }
p notes
wait_for("its end") { SolidQueue::Job.finished.count == 1 }
p counts, SolidQueue::Process.order(:kind).pluck(:kind)

puts "== many, after a while, in a transaction"
20.times { |i| NoteJob.perform_later("n#{i}") }
wait_for("twenty") { Note.count == 20 }
p notes.sort_by { |t| t[1..].to_i }.join(" ")
NoteJob.set(wait: 0.4).perform_later("later")
NoteJob.perform_later("sooner")
wait_for("both") { Note.count == 2 }
p notes
ActiveRecord::Base.transaction { NoteJob.perform_later("rolled back"); raise ActiveRecord::Rollback }
ActiveRecord::Base.transaction { NoteJob.perform_later("committed") }
wait_for("the committed one") { Note.count == 1 }
sleep 0.2
p notes
ActiveJob.perform_all_later(NoteJob.new("all 1"), NoteJob.new("all 2"))
wait_for("all") { Note.count == 2 }
p notes.sort

puts "== a failed one, and one tried again"
FailJob.perform_later("luck")
wait_for("the failure") { SolidQueue::FailedExecution.count == 1 }
failed = SolidQueue::FailedExecution.last
p failed.exception_class, failed.message, failed.job.status
failed.retry
wait_for("the second failure") { SolidQueue::FailedExecution.where.not(id: failed.id).count == 1 }
SolidQueue::FailedExecution.last.discard
p SolidQueue::FailedExecution.count
RetryJob.perform_later
wait_for("the third run") { Note.count == 1 }
p notes

puts "== one at a time"
3.times { |i| TurnJob.perform_later("a", i) }
wait_for("the turns") { Note.count == 6 }
p notes.each_slice(2).all? { |a, b| a.sub("starts", "ends") == b }

puts "== stopped, and started again"
wait_for("the ends") { SolidQueue::ClaimedExecution.count == 0 }
supervisor.stop
p SolidQueue::Process.count
NoteJob.perform_later("while stopped")
sleep 0.3
p Note.count, SolidQueue::ReadyExecution.count
supervisor = start
wait_for("the one kept") { Note.count == 1 }
p notes
wait_for("its end") { SolidQueue::ClaimedExecution.count == 0 }
supervisor.stop
p counts.except("Job")
