# Thread, Mutex, Queue & co. for RuBEAM. Ruby threads share objects; RuBEAM
# processes do not (values are copied, nothing is aliased), so there is nothing
# for a lock to guard: synchronize just runs its block. A Queue is a value too:
# what one thread pushes, another does not see.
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
end

class ConditionVariable
  def wait(_mutex, _timeout = nil) = self
  def signal = self
  def broadcast = self
end

class Queue
  class ClosedQueueError < StopIteration; end

  def initialize(items = [])
    @items = items.to_a
    @closed = false
  end

  def push(x)
    @items << x
    self
  end

  def <<(x) = push(x)
  def enq(x) = push(x)

  def pop(non_block = false, timeout: nil)
    raise ThreadError, "queue empty" if @items.empty? && non_block

    @items.shift
  end

  def shift(*args, **kw) = pop(*args, **kw)
  def deq(*args, **kw) = pop(*args, **kw)
  def size = @items.size
  def length = size
  def empty? = @items.empty?
  def clear = (@items = []; self)
  def close = (@closed = true; self)
  def closed? = @closed
  def num_waiting = 0
end

class SizedQueue < Queue
  attr_reader :max

  def initialize(max)
    super()
    @max = max
  end
end

# A thread is a BEAM process (see RuBEAM.Native.Thread). What its block
# changes stays there; its result is `value`.
class Thread
  attr_accessor :name, :priority
  attr_reader :report_on_exception

  def initialize(*args, &block)
    raise ThreadError, "must be called with a block" unless block
    @report_on_exception = Thread.report_on_exception
    @pid = __native__(:Thread, :start, block, args)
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
