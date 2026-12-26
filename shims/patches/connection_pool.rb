# The connection_pool gem on RuBEAM's own pool (RuBEAM::Native::Pool, as Active
# Record's). The gem's TimedStack is an object every thread changes under a mutex;
# here each request is a process with its own memory, so the idle connections and
# the callers waiting for one live outside them all. A process that ends while it
# holds a connection gives its place back.
require "timeout"
require "rubeam/holder"
require "connection_pool/version"

class ConnectionPool
  class Error < ::RuntimeError; end
  class PoolShuttingDownError < ::ConnectionPool::Error; end
  class TimeoutError < ::Timeout::Error; end

  # What's in the pool: the connection, and how many times this process has it
  # checked out. A Holder, so that what a connection learns while it's used (a
  # socket opened, a counter) is there for the next one to use it.
  class Slot
    include RuBEAM::Holder
    attr_accessor :connection, :count, :discard, :used_at

    def initialize(connection)
      @connection = connection
      @count = 0
      @discard = nil
      @used_at = nil
    end
  end

  attr_reader :size

  def self.wrap(**kwargs, &block) = Wrapper.new(**kwargs, &block)

  # (nothing here forks)
  def self.after_fork = nil

  def initialize(timeout: 5, size: 5, auto_reload_after_fork: true, name: nil, &block)
    raise ArgumentError, "Connection pool requires a block" unless block

    @size = Integer(size)
    raise ArgumentError, "Connection pool size cannot be negative" if @size.negative?

    @timeout = Float(timeout)
    @create = block
    @key = "connection_pool-#{__native__(:Pool, :token)}"
  end

  def with(**kwargs)
    conn = checkout(**kwargs)
    begin
      yield conn
    ensure
      # (a connection that is a plain object: the block's changes are in conn)
      slot = ::Thread.current[@key]
      slot.connection = conn if slot
      checkin
    end
  end
  alias then with

  def discard_current_connection(&block)
    slot = ::Thread.current[@key]
    slot.discard = block || proc { |conn| conn } if slot
  end

  def checkout(timeout: @timeout, **)
    slot = ::Thread.current[@key]
    unless slot
      raise PoolShuttingDownError if __shut_down

      got = __native__(:Pool, :checkout, @key, @size, (timeout * 1000).to_i) if @size > 0
      raise TimeoutError, "Waited #{timeout} sec, #{available}/#{@size} available" unless got

      begin
        slot = got[0] || Slot.new(@create.call)
      rescue Exception
        __native__(:Pool, :checkin, @key, nil)
        raise
      end
      ::Thread.current[@key] = slot
    end
    slot.count += 1
    slot.connection
  end

  def checkin(force: false)
    slot = ::Thread.current[@key]
    unless slot
      raise ConnectionPool::Error, "no connections are checked out" unless force
      return
    end

    slot.count -= 1
    return if slot.count > 0 && !force

    ::Thread.current[@key] = nil
    slot.count = 0
    closing = slot.discard || __shut_down
    if closing
      __native__(:Pool, :checkin, @key, nil)
      # (what it raises is ignored, as in the gem)
      closing.call(slot.connection) rescue nil
    else
      slot.used_at = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
      __native__(:Pool, :checkin, @key, slot)
    end
    nil
  end

  def shutdown(&block)
    raise ArgumentError, "shutdown must receive a block" unless block
    __native__(:Pool, :reg_put, [:connection_pool_down, @key], block)
    __close_idle(&block)
  end

  def reload(&block)
    raise ArgumentError, "shutdown must receive a block" unless block
    __close_idle(&block)
  end

  def reap(idle_seconds: 60)
    raise ArgumentError, "reap must receive a block" unless block_given?
    raise ArgumentError, "idle_seconds must be a number" unless idle_seconds.is_a?(Numeric)
    raise PoolShuttingDownError if __shut_down

    now = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
    keep = []
    while (slot = __native__(:Pool, :take_idle, @key))
      if now - slot.used_at >= idle_seconds
        yield slot.connection
      else
        keep << slot
      end
    end
    keep.reverse_each { |s| __native__(:Pool, :put_idle, @key, s) }
    nil
  end

  # [free places, queued callers, connections nobody has checked out]
  def available = __native__(:Pool, :started, @key) ? __native__(:Pool, :stat, @key)[0] : @size
  def idle = __native__(:Pool, :stat, @key)[2]

  # the block given to shutdown
  def __shut_down = __native__(:Pool, :reg_get, [:connection_pool_down, @key])

  def __close_idle
    while (slot = __native__(:Pool, :take_idle, @key))
      yield slot.connection
    end
    nil
  end
end

require "connection_pool/wrapper"
