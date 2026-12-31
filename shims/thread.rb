# Thread, Mutex, Queue & co. for RuBEAM. Ruby threads share objects; RuBEAM
# processes do not (values are copied, nothing is aliased), so there is nothing
# for a lock to guard: synchronize just runs its block. A Queue is shared: it's
# how threads hand each other work.
class ThreadError < StandardError; end

class Mutex
  def initialize
    @locked = false
  end

  def synchronize = yield
  def lock = (@locked = true; self)
  def unlock = (@locked = false; self)
  def try_lock = (@locked ? false : (@locked = true))
  def locked? = @locked
  def owned? = @locked
  def sleep(timeout = nil) = __native__(:Lock, :nap, timeout && Float(timeout))
end

# The locks of an object that every thread does share (Compiler.SharedObjects):
# one thread at a time (RuBEAM.Native.Lock; one that dies lets go).
require "rubeam/holder"

module RuBEAM
  class SharedMutex < ::Mutex
    attr_reader :key

    def initialize = @key = __native__(:Lock, :key)
    def inspect = "#<Thread::Mutex:0x#{object_id.to_s(16).rjust(16, "0")}>"
    def to_s = inspect
    def class = ::Mutex
    def instance_of?(c) = c == ::Mutex

    def lock
      raise ThreadError, "deadlock; recursive locking" if owned?
      __native__(:Lock, :acquire, @key)
      self
    end

    def try_lock = owned? ? false : __native__(:Lock, :acquire, @key, 0)

    def unlock
      raise ThreadError, "Attempt to unlock a mutex which is not locked" unless locked?
      raise ThreadError, "Attempt to unlock a mutex which is locked by another thread/fiber" unless owned?
      __native__(:Lock, :release, @key)
      self
    end

    def synchronize
      lock
      begin
        yield
      ensure
        __native__(:Lock, :release, @key)
      end
    end

    def locked? = __native__(:Lock, :locked?, @key)
    def owned? = __native__(:Lock, :owned?, @key)

    def sleep(timeout = nil)
      unlock
      begin
        __native__(:Lock, :nap, timeout && Float(timeout))
      ensure
        lock
      end
    end
  end
end

class ConditionVariable
  def initialize = @key = __native__(:Lock, :key)
  def inspect = "#<Thread::ConditionVariable:0x#{object_id.to_s(16).rjust(16, "0")}>"
  def to_s = inspect

  def wait(mutex, timeout = nil)
    raise ArgumentError, "time interval must not be negative" if timeout && timeout < 0

    # with a lock that locks nothing, nobody else can change what's waited for: other threads have copies
    unless mutex.is_a?(RuBEAM::SharedMutex) || (defined?(RuBEAM::SharedMonitor) && mutex.is_a?(RuBEAM::SharedMonitor))
      return __native__(:Lock, :nap, Float(timeout)) if timeout
      raise NotImplementedError, "waiting for a condition that no other thread can signal: a thread has copies of the objects " \
                                 "it's given. Keep the lock and the condition in constants or a class's variables, or use a Queue"
    end

    raise ThreadError, "Attempt to unlock a mutex which is not locked" unless mutex.owned?

    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    __native__(:Lock, :wait, @key, mutex.key, timeout && Float(timeout)) or return
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start).round
  end

  def signal
    __native__(:Lock, :signal, @key)
    self
  end

  def broadcast
    __native__(:Lock, :broadcast, @key)
    self
  end
end

# The items are in a process of their own (RuBEAM.Native.ThreadQueue): threads
# share them, and pop waits for one. An item is a copy, as all a thread is given.
class Queue
  def initialize(items = [])
    raise TypeError, "can't convert #{items.class} into Array" unless items.respond_to?(:to_a)
    @queue = __native__(:ThreadQueue, :start, items.to_a, nil)
  end

  def push(x)
    raise ClosedQueueError, "queue closed" if __native__(:ThreadQueue, :push, @queue, x, false, nil) == "closed"
    self
  end

  def <<(x) = push(x)
  def enq(x) = push(x)

  def pop(non_block = false, timeout: nil)
    raise ArgumentError, "can't set a timeout if non_block is enabled" if non_block && timeout

    got = __native__(:ThreadQueue, :pop, @queue, non_block ? true : false, __seconds(timeout))
    raise ThreadError, "queue empty" if non_block && (got.nil? || got.empty?)
    got && got[0]
  end

  def shift(*args, **kw) = pop(*args, **kw)
  def deq(*args, **kw) = pop(*args, **kw)
  def size = __native__(:ThreadQueue, :size, @queue)
  def length = size
  def empty? = size == 0

  def clear
    __native__(:ThreadQueue, :clear, @queue)
    self
  end

  def close
    __native__(:ThreadQueue, :close, @queue)
    self
  end

  def closed? = __native__(:ThreadQueue, :closed, @queue)
  def num_waiting = __native__(:ThreadQueue, :waiting, @queue)

  # (a number, or what is one, as Active Support's 5.seconds. A String isn't)
  private def __seconds(timeout)
    raise TypeError, "no implicit conversion to float from string" if timeout.is_a?(String)
    timeout && Float(timeout)
  end
end

class SizedQueue < Queue
  attr_reader :max

  def initialize(max)
    raise ArgumentError, "queue size must be positive" unless max > 0
    @max = max
    @queue = __native__(:ThreadQueue, :start, [], max)
  end

  def max=(max)
    raise ArgumentError, "queue size must be positive" unless max > 0
    __native__(:ThreadQueue, :max, @queue, max)
    @max = max
  end

  def push(x, non_block = false, timeout: nil)
    raise ArgumentError, "can't set a timeout if non_block is enabled" if non_block && timeout

    case __native__(:ThreadQueue, :push, @queue, x, non_block ? true : false, __seconds(timeout))
    when "closed" then raise ClosedQueueError, "queue closed"
    when "full" then non_block ? raise(ThreadError, "queue full") : nil
    else self
    end
  end

  def <<(x) = push(x)
  def enq(*args, **kw) = push(*args, **kw)
end

# A thread is a BEAM process (see RuBEAM.Native.Thread). What its block
# changes stays there; its result is `value`.
class Thread
  attr_accessor :name, :priority
  attr_reader :report_on_exception

  def initialize(*args, &block)
    raise ThreadError, "must be called with a block" unless block
    @report_on_exception = Thread.report_on_exception
    # (`&:perform` is a name, looked up where it's called)
    run = block.is_a?(Proc) && !block.lambda? ? block : proc { |*given| block.call(*given) }
    @pid = __native__(:Thread, :start, run, args)
  end

  def self.start(*args, &block) = new(*args, &block)
  def self.fork(*args, &block) = new(*args, &block)
  def self.current = allocate.__at(__native__(:Thread, :current))
  def self.pass = nil
  def self.exit = __native__(:Thread, :kill, __native__(:Thread, :current))
  def self.abort_on_exception = false
  def self.abort_on_exception=(v)
    v
  end
  def self.report_on_exception = __native__(:Thread, :report_default)
  def self.report_on_exception=(v)
    __native__(:Thread, :report_default, v)
  end

  def report_on_exception=(v)
    @report_on_exception = v
    __native__(:Thread, :report_on, @pid, v)
  end

  def __at(pid)
    @pid = pid
    self
  end

  def value = __native__(:Thread, :join, @pid, nil)[0]

  def join(limit = nil)
    __native__(:Thread, :join, @pid, limit && (limit * 1000).to_i) && self
  end

  def alive? = __native__(:Thread, :alive, @pid)
  def stop? = !alive?

  def status
    return "run" if alive?
    __native__(:Thread, :failed, @pid) ? nil : false
  end

  def kill
    __native__(:Thread, :kill, @pid)
    self
  end
  alias exit kill
  alias terminate kill

  def ==(other) = other.is_a?(Thread) && other.__pid == @pid
  def __pid = @pid
  def inspect = "#<Thread #{status || "dead"}>"
  # `Thread.current[:k]` (rewritten at compile time, see RuBEAM.Lower): the
  # process dictionary, since a request runs in its own process
  def self.__tl_get(k) = __native__(:Server, :pget, k)
  def self.__tl_set(k, v) = __native__(:Server, :pput, k, v)
  def self.__tl_key?(k) = __native__(:Server, :pkey?, k)

  # nothing raises into another process from outside (there's no Thread#raise),
  # so there are no interrupts to hold back
  def self.handle_interrupt(_mask) = yield
  def self.pending_interrupt?(_error = nil) = false

  Mutex = ::Mutex
  Queue = ::Queue
  SizedQueue = ::SizedQueue
  ConditionVariable = ::ConditionVariable
end
