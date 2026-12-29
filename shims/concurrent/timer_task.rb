# A block run every so often on a thread of its own, until `shutdown`. As in the pool, it
# works on copies of what it names: it's for what is done outside (a row written, a line
# logged). Observers are called on that thread too, with the time, the value and the error.
require "concurrent/errors"

module Concurrent
  class TimerTask
    EXECUTION_INTERVAL = 60
    FIXED_DELAY = :fixed_delay
    FIXED_RATE = :fixed_rate

    attr_reader :execution_interval, :interval_type

    def self.execute(opts = {}, &task) = new(opts, &task).execute

    def initialize(opts = {}, &task)
      raise ArgumentError, "no block given" unless task

      @execution_interval = opts.fetch(:execution_interval, EXECUTION_INTERVAL).to_f
      raise ArgumentError, "must be greater than zero" unless @execution_interval > 0
      @interval_type = opts.fetch(:interval_type, FIXED_DELAY)
      raise ArgumentError, "interval_type must be either #{FIXED_DELAY} or #{FIXED_RATE}" unless [FIXED_DELAY, FIXED_RATE].include?(@interval_type)

      @run_now = opts[:now] || opts[:run_now]
      @task = task
      @observers = []
      @thread = nil
      @stop = nil
    end

    def add_observer(observer = nil, func = :update, &block)
      raise ArgumentError, "should pass observer as a first argument or block" unless observer || block
      raise ArgumentError, "an observer is added before `execute`: the task's thread has a copy" if @thread

      @observers << (block || observer.method(func))
      observer || block
    end

    def count_observers = @observers.size

    def execute
      return self if running?

      @stop = stop = Thread::Queue.new
      task, observers, every, rate, now = @task, @observers, @execution_interval, @interval_type == FIXED_RATE, @run_now
      this = self
      @thread = Thread.new do
        wait = now ? 0 : every
        until stop.pop(timeout: wait)
          from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          value = reason = nil
          begin
            value = task.call(this)
          rescue StandardError => e
            reason = e
          end
          observers.each { |o| o.call(Time.now, value, reason) }
          wait = rate ? [every - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - from), 0].max : every
        end
      end
      self
    end

    def running? = !@thread.nil? && @thread.alive?

    # (what runs now is let finish)
    def shutdown
      @stop << true if @stop
      true
    end

    def kill
      @thread.kill if running?
      true
    end

    def wait_for_termination(timeout = nil) = @thread.nil? || !@thread.join(*[timeout].compact).nil?
  end
end
