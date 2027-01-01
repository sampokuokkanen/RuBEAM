# A block given to an object's own each: what it does to the object, and to what's named as it
class Other
  def each = @runs = 1
end
class Items
  attr_accessor :n
  def initialize = @n = 0
  def each = yield(1)
end
f = Items.new
count = 0
f.each { f.n += 1; count += 1 }
p f.n, count
class Rows
  attr_reader :runs
  def initialize = @runs = 0
  def each
    @runs += 1
    yield []
  end
end
f = Rows.new
count = 0
f.each { |f| f << 1; count += 1 }
p f.runs, count
class Counter
  attr_accessor :n
  def initialize = @n = 0
  def each
    @n += 10
    yield 1
    yield 2
  end
end
f = Counter.new
seen = []
f.each { |x| next if x == 1; seen << x }
p f.n, seen
f.each { |x| seen << f.n }
p f.n
g = Counter.new
t = 0
g.each { |x| [1, 2].each { |y| next if y == 1; t += y } }
p t, g.n
