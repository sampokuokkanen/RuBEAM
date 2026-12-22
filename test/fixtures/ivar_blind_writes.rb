# Runs of ivar writes whose values call methods of self: the writes are gathered
# only when no value can see the object's state. Holders (as in Rails) and value
# objects alike.
require "corundum/holder"

class Clock
  include Corundum::Holder

  def initialize
    @n = 0
  end

  def tick = 7

  def start!
    @a = tick
    @b = tick + 1
    @c = [tick]
  end

  # reads an ivar written just before it
  def reads!
    @a = 1
    @b = sum
    @c = @b + 1
  end

  def sum = (@a || 0) + 10

  # a value whose method writes state
  def writes!
    @a = 2
    @b = bump
    @c = @n
  end

  def bump
    @n += 1
    @n
  end

  def show = [@a, @b, @c, @n].inspect
end

class SubClock < Clock
  # an override that reads state: tick isn't blind in Clock#start! either
  def tick = (@a || 100)
end

c = Clock.new
c.start!
puts c.show
c.reads!
puts c.show
c.writes!
puts c.show
s = SubClock.new
s.start!
puts s.show

module Stamp
  def stamp = 5
  def mark!
    @x = stamp
    @y = stamp
  end
end

class Paper
  include Corundum::Holder
  include Stamp
  def stamp = (@x || 0) + 1
  def show = [@x, @y].inspect
end

pa = Paper.new
pa.mark!
puts pa.show

class Plain
  def now = 3
  def go!
    @p = now
    @q = now * 2
    self
  end
  def show = [@p, @q].inspect
end

puts Plain.new.go!.show

class Timer
  include Corundum::Holder
  def now = 9
  def start!
    @t = now
    @u = now + 1
    @v = "x#{now}"
  end
  def show = [@t, @u, @v].inspect
end

t = Timer.new
copy = t
t.start!
puts copy.show
