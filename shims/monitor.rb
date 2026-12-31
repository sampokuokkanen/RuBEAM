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
  def new_cond = ConditionVariable.new
end

class Thread
  Monitor = ::Monitor
end

module RuBEAM
  # (as SharedMutex, and a thread may take one it has)
  class SharedMonitor < ::Monitor
    def initialize = @key = __native__(:Lock, :key)
    def inspect = "#<Thread::Monitor:0x#{object_id.to_s(16).rjust(16, "0")}>"
    def enter = __native__(:Lock, :acquire, @key)
    def mon_enter = enter
    def try_enter = __native__(:Lock, :acquire, @key, 0)
    def mon_try_enter = try_enter

    def exit
      raise ThreadError, "current thread not owner" unless mon_owned?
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
  end
end

module MonitorMixin
  def mon_initialize = nil
  def synchronize = yield
  def mon_synchronize = yield
  def mon_enter = nil
  def mon_exit = nil
  def mon_try_enter = true
  def try_mon_enter = true
  def mon_locked? = false
  def mon_owned? = false
  def new_cond = ConditionVariable.new
end
