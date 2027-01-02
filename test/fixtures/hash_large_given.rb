# What a large Hash is to others: a class of its own [], eql? in an Array, a Hash given in the last place by send, format
class Str < String; end
h = { "k" => 1 }.compare_by_identity
k = Str.new("k")
p h.key?(k), h[k], h.include?(k), h.has_key?(k), h.member?(k), h.fetch(k, :no)
class H < Hash
  def [](key) = "override"
  def key?(k) = false
  def fetch(*) = "fetch"
end
h = H.new
h[:x] = "stored"; h[:n] = nil
p format("%{x}", h), format("%<x>s|%{n}", h), "%{x}" % h
d = H.new("dflt"); p format("%{zz}", d)
e = H.new { |hh, k| "proc #{k}" }; p format("%{zz}", e)
begin; format("%{zz}", h); rescue KeyError => x; puts x.message; end
class DD < Hash; def default(k = nil) = "own default #{k}"; end
p format("%{zz}", DD.new)
a = (0...25).to_h { |i| [i, i] }
b = a.to_a.reverse.to_h
p a.eql?(b), [a].eql?([b]), {x: a}.eql?({x: b}), a == b, [a] == [b]
c = b.merge(3 => 3.0); p a.eql?(c), [a].eql?([c]), [a] == [c]

class C
  attr_reader :log
  def initialize = @log = []
  def accept(h, **kw) = (@log << 1; [h.size, kw.size])
  def maybe(h = nil, **kw) = (@log << 1; [h&.size, kw.size])
  def only(h) = (@log << 1; h.size)
  def kws(a: 0, **kw) = (@log << 1; [a, kw.size])
  def rest(*a, **kw) = (@log << 1; [a.size, kw.size])
end
payload = {}; 25.times { |i| payload[:"k#{i}"] = i }
small = { a: 1 }; str = { "a" => 1 }
c = C.new
def try = yield.inspect rescue "#{$!.class}"
[payload, small, str].each do |h|
  puts try { c.send(:accept, h) }, try { c.public_send(:accept, h) }, try { c.send(:maybe, h) }, try { c.send(:only, h) }, try { c.send(:rest, h) }, try { c.send(:rest, 1, h) }
  args = [h]; puts try { c.send(:maybe, *args) }, try { c.send(:rest, *args) }, try { c.maybe(*args) }
  n = [:maybe][0]; puts try { c.send(n, h) }, try { c.send(n, *args) }
  puts try { c.send(:maybe, **h) }, try { c.send(:kws, **h) }, try { c.send(:rest, **h) }, try { c.send(n, **h) }, try { c.send(:only, **h) }
end
puts try { c.send(:kws, a: 2) }, try { c.send(:kws, a: 2, **payload) }, try { c.send(:only, a: 1) }, c.log.size
def pass(c, *a, **k, &b) = c.send(*a, **k, &b)
puts try { pass(c, :maybe, payload) }, try { pass(c, :maybe, **payload) }, try { pass(c, :maybe, small) }, try { pass(c, :kws, a: 1) }
