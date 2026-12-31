# Conditions: timeouts, and what a lock that nobody shares does
require "monitor"
class L
  M = Mutex.new; C = ConditionVariable.new
  def self.w(t) = M.synchronize { C.wait(M, t) ? :ok : :late }
end
p L.w(0.01)
begin; L.w(-1); rescue ArgumentError => e; puts e.message; end
t = Thread.new { L.w(5_000_000) }
sleep 0.05
L::C.signal
p t.value
class Box
  include MonitorMixin
  def initialize = (super(); @c = new_cond)
  def go = synchronize { @c.wait(0.01) }
end
p Box.new.go
m = Mutex.new; c = ConditionVariable.new
p m.synchronize { c.wait(m, 0.01) }.class
puts c.inspect[0, 29], c.to_s[0, 12]
class Pool
  def initialize = (@m = Mutex.new; @c = ConditionVariable.new)
end
puts Pool.new.inspect[0, 6]
