# arrays that a loop only appends to, in every shape of loop
def nested(l)
  out = [0]
  l.each { |x| x.each { |y| out << y } }
  out
end

def both(n)
  odd, even = [], []
  n.times { |i| i.odd? ? odd << i : even << i }
  n.times { |i| if i.odd? then odd.push(-i) else even.push(-i) end }
  [odd, even]
end

def skipping(l)
  out = []
  l.each_with_index do |x, i|
    next if x == 2
    out << [x, i]
    break if x == 4
  end
  out
end

def mixed(h)
  keys = []
  h.each_key { |k| keys << k }
  h.each_value { |v| i = 0; while i < v do keys << i; i += 1 end }
  1.upto(2) { |i| 3.downto(2) { |j| keys << i * j } }
  keys
end

def returned(l)
  out = [1]
  l.each { |x| out << x; return out if x == 3 }
  out
end

def value_used(l)
  out = []
  r = l.each { |x| out << x }
  s = l.map { |x| out << x; out.size }
  [r, s, out]
end

# the receiver of each is an object with an each of its own, whose block's value it uses
class Feed
  def initialize(l) = @l = l

  def each
    @seen = []
    @l.map { |x| @seen << yield(x).dup }
    self
  end

  def seen = @seen
end

def through_object(feed, l)
  out = []
  l.each { |x| feed.each { |y| out << x * y } }
  [out, feed.seen]
end

def in_while(feed)
  out = []
  i = 0
  while i < 2
    feed.each { |y| out << y + i }
    i += 1
  end
  [out, feed.seen]
end

def other_receivers(s, out)
  3.times { |i| s << i.to_s }
  3.times { |i| out << i }
  [s, out]
end

def rescued(l)
  out = []
  begin
    l.each { |x| raise "stop" if x == 3; out << x }
  rescue => e
    out << e.message
  end
  l.each do |x|
    begin
      Integer(x)
      out << x
    rescue TypeError
      out << :bad
    end
  end
  out
end

def shadowed(l)
  out = []
  l.each { |x| [[9]].each { |out| out << x }; out << x }
  out
end

def reset(l)
  out, all = [], []
  l.each { |x| x == 0 ? (all << out; out = []) : out << x }
  all << out
end

p nested([[1, 2], [], [3]]), both(5), skipping([1, 2, 3, 4, 5]), mixed({ a: 1, b: 2 }), returned([2, 3, 4]), returned([]), value_used([5, 6])
p through_object(Feed.new([1, 2]), [10, 20]), in_while(Feed.new([1, 2]))
p other_receivers(+"s", [7]), other_receivers([], Set[1]), rescued([1, 2, 3, nil]), shadowed([1, 2]), reset([1, 2, 0, 3, 0])
long = []
2000.times { |i| long << i }
p long.size, long.first(3), long.last(2), long.sum

# left from inside the loop, where the array is the caller's
def upto(out, n) = [1, 2, 3].each { |x| out << x; return if x == n }
def count_to(out, n)
  total = 0
  [1, 2, 3].each { |x| out << x; total += x; return total if x == n }
end
def pairs(out, log)
  [1, 2].each { |x| [3, 4].each { |y| out << [x, y]; log.push(-y); return :in if x == 2 } }
end
def while_to(out, n)
  i = 0
  while true
    out << i
    return out.size if i == n
    i += 1
  end
end
def ensured(out, n)
  [1, 2, 3].each { |x| out << x; return x if x == n }
ensure
  out << :end
end
def broken(out, n) = [1, 2, 3].each { |x| out << x; break x if x == n }
def copied(out) = [1, 2, 3].each { |x| out << x; return out.dup if x == 2 }
class Path
  def initialize = @all = [0]
  attr_reader :all
  def walk(out, n) = [1, 2, 3].each { |x| out << x; @all << x; return self.class if x == n }
end
def each_way(l)
  log = []
  path = Path.new
  p upto(l, 2), count_to(l, 2), pairs(l, log), log, while_to(l, 2), ensured(l, 1), broken(l, 2), copied(l), path.walk(l, 2), path.all
  l
end
p each_way([0]), each_way([])
