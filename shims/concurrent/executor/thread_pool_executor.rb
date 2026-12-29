# A pool of threads that run the tasks posted to it: RuBEAM.Native.ThreadPool. As with
# Thread, a task works on copies of what its block names: what it does to them
# isn't seen where it was posted. It's for tasks done for what they do outside
# (a request, a query, a log line).
require "concurrent/errors"

module Concurrent
  class ThreadPoolExecutor
    DEFAULT_MAX_POOL_SIZE = 2_147_483_647
    DEFAULT_MIN_POOL_SIZE = 0
    DEFAULT_MAX_QUEUE_SIZE = 0
    DEFAULT_THREAD_IDLETIMEOUT = 60
    DEFAULT_SYNCHRONOUS = false
    FALLBACK_POLICIES = [:abort, :discard, :caller_runs].freeze

    attr_reader :name, :min_length, :max_length, :max_queue, :idletime, :synchronous, :fallback_policy

    def initialize(opts = {})
      @name = opts[:name]
      @min_length = opts.fetch(:min_threads, DEFAULT_MIN_POOL_SIZE).to_i
      @max_length = opts.fetch(:max_threads, DEFAULT_MAX_POOL_SIZE).to_i
      @idletime = opts.fetch(:idletime, DEFAULT_THREAD_IDLETIMEOUT).to_i
      @max_queue = opts.fetch(:max_queue, DEFAULT_MAX_QUEUE_SIZE).to_i
      @synchronous = opts.fetch(:synchronous, DEFAULT_SYNCHRONOUS)
      @fallback_policy = opts.fetch(:fallback_policy, :abort)

      raise ArgumentError, "`synchronous` cannot be set unless `max_queue` is 0" if @synchronous && @max_queue > 0
      raise ArgumentError, "#{@fallback_policy} is not a valid fallback policy" unless FALLBACK_POLICIES.include?(@fallback_policy)
      raise ArgumentError, "`max_threads` cannot be less than #{DEFAULT_MIN_POOL_SIZE}" if @max_length < DEFAULT_MIN_POOL_SIZE
      raise ArgumentError, "`min_threads` cannot be more than `max_threads`" if @min_length > @max_length

      @pool = __native__(:ThreadPool, :start, @max_length, @max_queue, @synchronous)
    end

    def post(*args, &task)
      raise ArgumentError, "no block given" unless task
      # (a block given as `&:perform` is a name, looked up where it's called)
      return true if __native__(:ThreadPool, :post, @pool, args, proc { |*given| task.call(*given) })

      case @fallback_policy
      when :abort then raise RejectedExecutionError
      when :discard then false
      else
        begin
          task.call(*args)
        rescue StandardError
          # (as in the pool)
        end
        true
      end
    end

    def <<(task)
      post(&task)
      self
    end

    def shutdown = __native__(:ThreadPool, :shutdown, @pool)
    def kill = __native__(:ThreadPool, :kill, @pool)
    def wait_for_termination(timeout = nil) = __native__(:ThreadPool, :wait, @pool, timeout && Float(timeout))

    def running? = __native__(:ThreadPool, :state, @pool) == "running"
    def shuttingdown? = __native__(:ThreadPool, :state, @pool) == "shuttingdown"
    def shutdown? = __native__(:ThreadPool, :state, @pool) == "shutdown"

    def queue_length = __native__(:ThreadPool, :count, @pool, "queue_length")
    def active_count = __native__(:ThreadPool, :count, @pool, "active_count")
    def largest_length = __native__(:ThreadPool, :count, @pool, "largest_length")
    def scheduled_task_count = __native__(:ThreadPool, :count, @pool, "scheduled_task_count")
    def completed_task_count = __native__(:ThreadPool, :count, @pool, "completed_task_count")

    # (a thread here is a task's own process: none waits for the next)
    def length = active_count
    def can_overflow? = @max_queue != 0
    def remaining_capacity = can_overflow? ? @max_queue - queue_length : -1
    def serialized? = false
    def auto_terminate? = true
  end
end
