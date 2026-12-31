# Monitor / MonitorMixin for RuBEAM: reentrant locks with nothing shared to
# guard (see thread.rb), so synchronize runs its block.
require "thread"

class Monitor
  def synchronize = yield
  def mon_synchronize = yield
  def enter = nil
  def exit = nil
  def mon_enter = nil
  def mon_exit = nil
  def try_enter = true
  def mon_locked? = false
  def mon_owned? = false
  def new_cond = MonitorMixin::ConditionVariable.new(self)
  def mon_check_owner = nil
end

class Thread
  Monitor = ::Monitor
end

module RuBEAM
  # (as SharedMutex, and a thread may take one it has)
  class SharedMonitor < ::Monitor
    attr_reader :key

    def initialize = @key = __native__(:Lock, :key)
    def inspect = "#<Thread::Monitor:0x#{object_id.to_s(16).rjust(16, "0")}>"
    def to_s = inspect
    def class = ::Monitor
    def instance_of?(c) = c == ::Monitor
    def enter = __native__(:Lock, :acquire, @key)
    def mon_enter = enter
    def try_enter = __native__(:Lock, :acquire, @key, 0)
    def mon_try_enter = try_enter

    def exit
      mon_check_owner
      __native__(:Lock, :release, @key)
    end

    def mon_exit = self.exit

    def synchronize
      enter
      begin
        yield
      ensure
        __native__(:Lock, :release, @key)
      end
    end

    def mon_synchronize(&) = synchronize(&)
    def mon_locked? = __native__(:Lock, :locked?, @key)
    def mon_owned? = __native__(:Lock, :owned?, @key)
    def owned? = mon_owned?

    def mon_check_owner
      raise ThreadError, "current fiber not owner" unless mon_owned?
    end
  end
end

module MonitorMixin
  class ConditionVariable
    def initialize(monitor)
      @monitor = monitor
      @cond = ::ConditionVariable.new
    end

    def wait(timeout = nil)
      @monitor.mon_check_owner
      @cond.wait(@monitor, timeout) ? true : false
    end

    def wait_while
      wait while yield
    end

    def wait_until
      wait until yield
    end

    def signal
      @monitor.mon_check_owner
      @cond.signal
    end

    def broadcast
      @monitor.mon_check_owner
      @cond.broadcast
    end
  end

  def mon_initialize = nil
  def synchronize = yield
  def mon_synchronize = yield
  def mon_enter = nil
  def mon_exit = nil
  def mon_try_enter = true
  def try_mon_enter = true
  def mon_locked? = false
  def mon_owned? = false
  def mon_check_owner = nil
  def new_cond = MonitorMixin::ConditionVariable.new(self)
end
