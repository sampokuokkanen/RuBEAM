# merging an object into a Hash calls its to_hash
class Options
  def initialize(h) = @h = h
  def to_hash = @h.dup
end
class Other; end
o = Options.new({ a: 9, b: 2 })
h = { a: 1 }
p h.merge(o), h.merge(o) { |k, x, y| x + y }, h
h.merge!(o)
p h
g = { z: 0 }
g.update(o, { c: 3 })
p g
begin
  h.merge(Other.new)
rescue TypeError => e
  puts e.message
end
# setbyte changes the string it's called on
s = "abc".dup

p s.setbyte(1, 66)
p s
p s.setbyte(-1, 0x43)
p s
begin
  s.setbyte(3, 1)
rescue IndexError => e
  puts e.message
end
warn "to stderr", uplevel: 0
