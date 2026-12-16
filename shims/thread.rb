# Mutex, Queue & co. for Corundum. Ruby threads share objects; Corundum
# processes don't (values are copied, nothing is aliased), so there's nothing
# for a lock to guard: synchronize just runs its block. Real concurrency is
# processes (each request gets its own; see corundum/server).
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

class Thread
  # `Thread.current[:k]` (rewritten at compile time, see Corundum.Lower): the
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
