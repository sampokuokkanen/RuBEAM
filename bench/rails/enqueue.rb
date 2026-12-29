# What enqueueing a job costs, with Sidekiq and with Active Job on it. Needs a Redis that
# may be emptied: REDIS_URL. The flags are those of test/rails/run.sh's aj_sidekiq:
#   REDIS_URL=redis://127.0.0.1:6399/5 ./rubeam --compile … bench/rails/enqueue.rb
# PIECE=<substring> runs some of them; SECONDS_EACH and ROUNDS make it longer.
require "active_job"
require "logger"
require "sidekiq"
require "active_job/queue_adapters/sidekiq_adapter"
ActiveJob::Base.logger = Logger.new(nil)
ActiveJob::Base.queue_adapter = :sidekiq
Sidekiq.configure_client { |c| c.logger = nil; c.redis = {url: ENV.fetch("REDIS_URL"), size: 16} }
class Plain
  include Sidekiq::Job
  def perform(id, opts) = nil
end
class Later < ActiveJob::Base
  def perform(id, opts) = nil
end
def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
def queued = Sidekiq.redis { |c| c.llen("queue:default") }

SECONDS = (ENV["SECONDS_EACH"] || "1").to_f
ROUNDS = (ENV["ROUNDS"] || "4").to_i

# jobs per second, the best round: each thread enqueues for SECONDS. What was
# enqueued is counted in Redis, and must be what the threads say they did
def bench(name, threads, per_call = 1, &enqueue)
  return if ENV["PIECE"] && !name.include?(ENV["PIECE"])
  rates = (ROUNDS + 1).times.map do
    Sidekiq.redis { |c| c.flushdb }
    from = now
    counts = threads.times.map do |t|
      Thread.new do
        n = 0
        while now - from < SECONDS
          (per_call == 1 ? 20 : 1).times { |i| enqueue.call(t * 1000 + i) }
          n += (per_call == 1 ? 20 : 1) * per_call
        end
        n
      end
    end.map(&:value)
    took = now - from
    raise "lost jobs: #{queued} of #{counts.sum}" unless queued == counts.sum
    counts.sum / took
  end.drop(1)
  puts format("%-28s %2d threads %9d jobs/s  %7.1f us a job  (%d-%d)", name, threads, rates.max, threads * 1e6 / rates.max, rates.min, rates.max)
end

BULK = Array.new(1000) { |i| [i, {"user" => 12, "kind" => "mail"}] }
ARGS = {"user" => 12, "kind" => "mail", "tags" => ["a", "b"]}
bench("a bare LPUSH", 1) { |i| Sidekiq.redis { |c| c.call("LPUSH", "queue:default", "x") } }
[1, 4, 8].each { |n| bench("perform_async", n) { |i| Plain.perform_async(i, ARGS) } }
[1, 4, 8].each { |n| bench("perform_later", n) { |i| Later.perform_later(i, ARGS) } }
bench("perform_bulk of 1000", 1, 1000) { |i| Plain.perform_bulk(BULK) }
Sidekiq.redis { |c| c.flushdb }
