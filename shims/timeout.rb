# `require "timeout"` for RuBEAM: see RuBEAM.Native.Deadline. What waits in the
# block (sleep, sockets, queues, threads, commands) ends in time; a computation
# isn't interrupted, and raises once it's done.
module Timeout
  VERSION = "0.6.1"

  # what a wait raises: no StandardError, so that a `rescue => e` in the block
  # doesn't take it
  class ExitException < Exception
  end

  class Error < RuntimeError
  end

  def self.timeout(sec, klass = nil, message = nil)
    return yield(sec) if sec == nil || sec.zero?
    raise ArgumentError, "Timeout sec must be a non-negative number" if 0 > sec

    ends = __native__(:Deadline, :start, sec.to_f)
    begin
      value = yield(sec)
    rescue ExitException
      # (the time of a timeout around this one)
      raise unless __native__(:Deadline, :passed, ends)
    ensure
      __native__(:Deadline, :stop, ends)
    end
    raise klass || Error, message || "execution expired" if __native__(:Deadline, :passed, ends)
    value
  end

  # `include Timeout`
  def timeout(sec, klass = nil, message = nil, &block) = Timeout.timeout(sec, klass, message, &block)
  private :timeout
end
