# `x << a << b`: what each add goes to
class Log
  attr_reader :items, :calls
  def initialize = (@items = []; @calls = 0)
  def <<(x) = (@calls += 1; @items << x; self)
end
log = Log.new
log << 1 << 2 << 3
p log.items, log.calls
class Page
  def initialize = @log = Log.new
  def go = (@log << "a" << "b"; @log.items)
end
p Page.new.go

class Out
  def initialize = (@out = []; @s = +"")
  def mark = (@out << :mark; 9)
  def go = (@out << 1 << self.mark << 3; @out)
  def pre = (@s << "P"; "x")
  def str = (@s << "a" << self.pre << "b"; @s)
end
p Out.new.go
p Out.new.str

class Bytes
  def initialize(l) = @l = l
  def value = @l.shift
  def [](_) = @l.shift
  attr_reader :l
end
class Other; attr_reader :value; end
b = Bytes.new([1, 2, 3, 4])
p b.value << 4 << 4, b.l
c = Bytes.new([1, 2, 3, 4])
p c[0] << 4 << 4, c.l
f = ->(x) { puts "called"; x }
p f[1] << 2 << 3

h = { k: [] }
h[:k] << 1 << (h[:k] = [9]; 5) << 6
p h
h = { k: [] }
h[:k] << 1 << h.delete(:k).size << 3
p h
class Holds; attr_accessor :v; end
w = Holds.new; w.v = []
w.v << 1 << (w.v = [9]; 5) << 6
p w.v

class CV
  @@l = []
  def self.go = (@@l << 1 << 2; @@l)
  attr_accessor :h, :n
  attr_reader :list
  def initialize = (@h = {a: []}; @n = 0; @list = {k: [[]]})
  def key = (@n += 1; :"k#{@n}")
  def headers = @h
  def a = ((@z ||= []) << 1 << 2; @z)
  def b = (((@y ||= {})[:k] ||= []) << 1; ((@y ||= {})[:k] ||= []) << 2 << 3; @y)
  def c = ((@h[key] ||= []) << 1 << 2; [@h, @n])
  def d = ((@h[:s] ||= +"") << "x" << key.to_s << "y"; @h[:s])
end
p CV.go
c = CV.new
p c.a, c.b, c.c.last, c.d
c.h[:a] << 1 << 2
c.h[:a].push(3).concat([4, 5]) << 6
c.list[:k][0] << 7 << 8
p c.h, c.list
h = {}
(h[:a] ||= []) << 1 << 2
(h[:a] ||= []) << 3 << 4
(h["x".to_sym] ||= +"") << "a" << "b"
p h
S = Struct.new(:l)
s = S.new([[]])
s.l[0] << 1 << 2
s.l << 3 << 4
p s.l
l = nil
(l ||= []) << 1 << 2
p l
class Registry
  attr_reader :kept
  def self.list = @list ||= []
  def self.one = @one ||= new
  def self.table = @table ||= Hash.new { |h, k| h[k] = [] }
  def initialize = @kept = []
  def own = @own ||= []
  def go = (own << 1 << 2; own.push(3) << 4; own)
end
Registry.list << 1 << 2
Registry.list.push(3).concat([4]) << 5
Registry.one.kept << 1 << 2
Registry.one.own << 1 << 2
Registry.table[:a] << 1 << 2
p Registry.list, Registry.one.kept, Registry.one.own, Registry.table[:a], Registry.new.go
r = Registry.new
r.own << 1 << 2
p r.own

# an argument that changes what's added to
x = [1, 2]
x << 3 << x.shift
h = { q: [1, 2] }
h[:q] << 3 << h[:q].shift
p x, h
class Rot
  attr_accessor :v
  def initialize = (@l = [1, 2]; @s = +"abc"; @v = [1, 2])
  def rot(v) = (@l << v << @l.shift; @l)
  def m(v) = (@l << v << take; @l)
  def take = @l.pop
  def str = (@s << "d" << @s.slice!(0); @s)
end
p Rot.new.rot(3), Rot.new.m(3), Rot.new.str
r = Rot.new
r.v << 3 << r.v.shift << 4
p r.v
r.v = [1]
r.v << 2 << (r.v = [1, 2]; 3)
p r.v
LIST = [1, 2]
def rotate = LIST << 3 << LIST.shift
rotate
p LIST

# a new list, not an element
class Grid; attr_accessor :a, :s; def initialize = (@a = [[], []]; @s = +"abc"); end
g = Grid.new
part = g.a[0..0] + [8]
part << 9 << 10
p part, g.a

# a reader of its own in a subclass
class Base; attr_accessor :v; def initialize(v) = @v = v; end
class Twice < Base; def v = @v.map { |x| x * 2 }; end
b = Twice.new([1])
p b.v.push(4).push(5)

# in a constant's Hash
module Reg
  ALL = {}
  def self.one(k, v) = (ALL[k] ||= []) << v
  def self.two(k, v) = (ALL[k] ||= []) << v << v
end
Reg.one(:a, 1)
Reg.two(:a, 2)
Reg.two(:b, 3)
p Reg::ALL
