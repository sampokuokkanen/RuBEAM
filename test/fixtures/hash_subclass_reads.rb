# Reads of a Hash subclass through super and inherited: a class's own
# `default` answers a missing key, as Hash#[] asks it.
class Dflt < Hash
  def default(k) = "dflt #{k}"
  def [](k) = super(k.to_s)
end
h = Dflt.new
h["a"] = 1
p h[:a], h[:b], h.fetch("a")

class Plain < Hash
  def default(k) = "plain #{k}"
end
pl = Plain.new
pl[:x] = 2
p pl[:x], pl[:y]

class Sym < Hash
  def [](k) = super(k.to_sym)
  def fetch(k, *d) = super(k.to_sym, *d)
  def key?(k) = super(k.to_sym)
end
q = Sym.new
q[:x] = nil
q[:y] = false
p q["x"], q["y"], q["z"], q.fetch("x"), q.fetch("y", 5), q.fetch("z", 5), q.key?("x"), q.key?("z")
begin
  q.fetch("z")
rescue KeyError => e
  p e.message
end

# some class's [] changes its object: every `x[k]` may, so these supers take
# the calling convention of a method that may change self
class Counter
  def initialize = @n = 0
  def [](k) = (@n += 1; k)
  def n = @n
end
c = Counter.new
c[1]; c[2]
p c.n
