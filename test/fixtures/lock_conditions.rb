# A thread that waits for a condition lets go of the lock until it's signalled
require "monitor"
require "timeout"
# a queue with two conditions, by a monitor
class Pipe
  LOCK = Monitor.new
  FILLED = LOCK.new_cond
  EMPTIED = LOCK.new_cond
  @items = []
  def self.put(x) = LOCK.synchronize { EMPTIED.wait_until { @items.size < 3 }; @items += [x]; FILLED.signal }
  def self.take = LOCK.synchronize { FILLED.wait_while { @items.empty? }; x, *@items = @items; EMPTIED.signal; x }
end
takers = 3.times.map { Thread.new { 20.times.map { Pipe.take } } }
putters = 3.times.map { |i| Thread.new { 20.times { |j| Pipe.put(i * 100 + j) } } }
putters.each(&:join)
p takers.flat_map(&:value).sort == 3.times.flat_map { |i| 20.times.map { |j| i * 100 + j } }

class Gate
  LOCK = Mutex.new
  OPEN = ConditionVariable.new
  @open = false
  @through = 0
  class << self
    attr_reader :through
    def enter = LOCK.synchronize { OPEN.wait(LOCK) until @open; @through += 1 }
    def open = LOCK.synchronize { @open = true; OPEN.broadcast }
    def late(t) = LOCK.synchronize { OPEN.wait(LOCK, t) }
    def nested = LOCK.synchronize { Timeout.timeout(0.05) { OPEN.wait(LOCK) } }
    def one = LOCK.synchronize { OPEN.signal.equal?(OPEN) }
  end
end
all = 5.times.map { Thread.new { Gate.enter } }
sleep 0.05
p Gate.through
Gate.open
all.each(&:join)
p Gate.through, Gate.late(0.01), Gate.one
begin
  Gate.nested
rescue Timeout::Error => e
  p e.class
end
p Gate::LOCK.locked?, Gate.late(0.01)
dead = Thread.new { Gate.late(nil) }
sleep 0.02
dead.kill
dead.join
w = Thread.new { Gate.late(2) }
sleep 0.02
Gate.one
p w.value.class
# a monitor taken twice is let go of altogether
class Twice
  LOCK = Monitor.new
  COND = LOCK.new_cond
  @v = nil
  def self.take = LOCK.synchronize { LOCK.synchronize { COND.wait(1) while @v.nil?; [@v, LOCK.mon_owned?] } }
  def self.put(v) = LOCK.synchronize { @v = v; COND.signal }
end
t = Thread.new { [Twice.take, Twice::LOCK.mon_owned?] }
sleep 0.02
Twice.put(7)
p t.value
begin
  Twice::COND.signal
rescue ThreadError => e
  puts e.message
end
class Local
  include MonitorMixin
  def initialize = (super(); @c = new_cond)
  def go = synchronize { @c.wait(0.001); @c.signal; :went }
end
p Local.new.go
