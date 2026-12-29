# frozen_string_literal: true

# RuBEAM: what sleeps is woken through a Queue, which every thread shares. Solid Queue
# has a pipe for this, as a signal handler of CRuby can't use a Queue; there's no
# IO.pipe here, and no process to fork that would need one.
module SolidQueue::Processes
  module Interruptible
    def initialize(...)
      super
      @wake_ups = Thread::Queue.new
    end

    def wake_up
      interrupt
    end

    private
      def interrupt
        @wake_ups << true
      end

      def interruptible_sleep(time)
        @wake_ups.clear if time > 0 && @wake_ups.pop(timeout: time.to_f)
      end
  end
end
