# A lock that a class or a module keeps guards what the class keeps, which every thread shares
module Store
  @tables = {}.freeze
  @lock = Mutex.new
  class << self
    def tables = @tables
    def change(key) = @lock.synchronize { @tables = @tables.merge(key => (@tables[key] || 0) + 1).freeze }
  end
end

class Counter
  LOCK = Mutex.new
  @count = 0
  @@total = 0
  @@lock = Monitor.new
  def self.count = @count
  def self.up = LOCK.synchronize { @count += 1 }
  def self.total = @@total
  def add = @@lock.synchronize { @@lock.synchronize { @@total += 1 } }
end

module Lazy
  extend self
  def lock = @lock ||= Mutex.new
  def seen = @seen || []
  def see(x) = lock.synchronize { @seen = seen + [x] }
end

TOP = Mutex.new
class Later
  def self.lock = @lock ||= Monitor.new
  def self.n = @n || 0
  def self.up = lock.synchronize { @n = n + 1 }
end

Lazy.lock
Later.lock
8.times.map do |i|
  Thread.new do
    25.times do |j|
      Store.change(j % 5)
      Counter.up
      Counter.new.add
      Lazy.see([i, j])
      Later.up
    end
  end
end.each(&:join)
p Store.tables.sort.to_h, Counter.count, Counter.total, Lazy.seen.size, Later.n

begin
  TOP.synchronize { TOP.synchronize { } }
rescue ThreadError => e
  puts e.message
end
p TOP.locked?, TOP.try_lock, TOP.locked?, Thread.new { TOP.try_lock }.value, TOP.unlock.equal?(TOP), TOP.locked?
begin
  TOP.synchronize { raise "in it" }
rescue => e
  p e.message, TOP.locked?
end

# a waiter lets the lock go
class Box
  LOCK = Mutex.new
  FULL = ConditionVariable.new
  @value = nil
  def self.take = LOCK.synchronize { FULL.wait(LOCK) while @value.nil?; @value }
  def self.put(v) = LOCK.synchronize { @value = v; FULL.signal }
end
taker = Thread.new { Box.take }
sleep 0.01
Box.put(5)
p taker.value
p TOP.inspect[0, 16], Counter::LOCK.inspect == Thread.new { Counter::LOCK.inspect }.value, Later.lock.inspect[0, 18]

# More ways to keep one
class Kept
  class << self
    attr_accessor :lock, :counts
  end
  self.lock = Mutex.new
  self.counts = {}
  FROZEN = Mutex.new.freeze
  @lazily = @lazily || Mutex.new
  @locks = { a: Mutex.new }.freeze
  def self.up(key, lock) = lock.synchronize { n = @counts[key] || 0; sleep 0.0005; @counts = @counts.merge(key => n + 1) }
  def self.all = lock.synchronize { FROZEN.synchronize { up(:a, @locks[:a]) } }
  def self.lazily = lock.synchronize { up(:b, @lazily) }
end
5.times.map { Thread.new { 4.times { Kept.all; Kept.lazily } } }.each(&:join)
p Kept.counts

# A class of the program's own that's called Monitor
module App
  class Monitor
    def check = "app's"
  end
  OWN = Monitor.new
  RUBYS = ::Monitor.new
  @own = Monitor.new
  def self.own = @own
end
p App::OWN.check, App.own.check, App::RUBYS.synchronize { 1 }
p App::RUBYS.instance_of?(Monitor), TOP.instance_of?(Mutex), TOP.class == Mutex, TOP.to_s == TOP.inspect
