# Allocation-heavy: immutable value objects, method calls, ivar reads.
# The hot loop is a method called 100 times so YJIT gets to compile it.
class Vec
  attr_reader :x, :y

  def initialize(x, y)
    @x = x
    @y = y
  end

  def +(other) = Vec.new(x + other.x, y + other.y)
  def dot(other) = x * other.x + y * other.y
end

def work(v, d, s, n)
  i = 0
  while i < n
    v = v + d
    s = (s + v.dot(d)) % 1_000_003
    i += 1
  end
  [v, s]
end

t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
v = Vec.new(0, 0)
d = Vec.new(1, 2)
s = 0
k = 0
while k < 100
  v, s = work(v, d, s, 30_000)
  k += 1
end
p [v.x, v.y, s]
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
