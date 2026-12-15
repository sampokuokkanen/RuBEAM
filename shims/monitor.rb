# Monitor / MonitorMixin for Corundum: reentrant locks with nothing shared to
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
