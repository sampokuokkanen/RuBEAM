# What a method changes in a parameter after an optional one reaches the caller's variable
class W
  def st(a, b = 1, h) = (h[a] = b; nil)
  def two(a = 0, b = 1, x, y)
    x << a
    y << b
    nil
  end
  def kw(a, b = 2, h, k: 3) = (h[a] = [b, k]; h.size)
  def again(a, b = 1, h)
    h = h.dup
    h[:mine] = a
    h
  end
  def leave(a, b = 1, out)
    seen = 0
    return add(out, a) if a > 1
    out << 0
  ensure
    seen += 1
  end
  def add(out, a)
    out << a
    out.size
  end
  def self.put(a, b = :b, l) = l.push(a, b)
  define_method(:dm) { |a, b = 5, l| l << a << b; nil }
  def early(a, b = 1, l)
    [1, 2].each { |i| l << i; return i if i == a }
    nil
  end
end
# another method of these names, with the change in another place
class V
  def st(h, k = nil) = (h[:v] = k; nil)
  def add(out) = out << :v
end
w = W.new
h = {}; w.st(:k, h); w.st(:j, 7, h); p h
a = []; b = []; w.two(a, b); w.two(:p, a, b); w.two(:q, :r, a, b); p a, b
g = {}; p w.kw(:x, g); w.kw(:y, 1, g); w.kw(:z, g, k: 9); w.kw(:u, 4, g, k: 0); p g
o = { o: 1 }; r = w.again(1, o); w.again(1, 2, o); p o, r
l = []; w.leave(1, l); p w.leave(2, l), w.leave(3, 9, l); p l
W.put(1, l); W.put(2, 3, l); p l
l = []; w.dm(1, l); w.dm(2, 3, l); p l
l = []; p w.early(1, l), w.early(2, 0, l); p l
k = :key; w.st(k, x: 1); p k
i = {}; V.new.st(i); V.new.st(i, 3); p i
n = :n; m = {}; w.st(n, 5, m); p n, m
class Keeps
  def initialize = (@h = {}; @w = W.new)
  def go = (@w.st(:a, @h); @w.st(:b, 2, @h); @h)
end
p Keeps.new.go
def top(a, b = 2, c) = (c << 1; [a, b, c])
l = []; top(1, l); top(1, 5, l); p l

# an optional one that the returned call changes, and an ensure
class Both
  def add(a)
    a << 1
    7
  end
  def f(a = [], b)
    return add(a)
  ensure
    seen = 1
  end
end
l = []
Both.new.f(l, [])
p l
o = []; Both.new.f([], o); p o
