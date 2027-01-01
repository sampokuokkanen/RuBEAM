# Hashes of more than 24 keys, which have a form of their own here, however they're made, with a default and without
class Key
  attr_reader :n
  def initialize(n) = @n = n
  def eql?(o) = o.is_a?(Key) && n == o.n
  def hash = n.hash
  def inspect = "K#{n}"
end
class Mine < Hash
  def extra = size
end
def raised
  yield
rescue => e
  "#{e.class}: #{e.message}"
end
SIZES = [0, 1, 24, 25, 26, 60]
def show(name, h)
  ks = h.keys
  puts "#{name} #{h.class} #{h.size} #{ks.first.inspect} #{ks.last.inspect} #{h.values.last.inspect} #{h[ks[1]].inspect} #{h["none"].inspect} #{h.key?(ks.last)} #{h.key?("none")} #{h.to_a.hash == h.dup.to_a.hash}"
end
SIZES.each do |n|
  s = (0...n).map { |i| "k#{i}" }
  pairs = s.map { |k| [k, k.upcase] }
  h = pairs.to_h
  show "to_h #{n}", h
  show "to_h block", s.to_h { |k| [k.to_sym, k] }
  show "twice", (s + s).each_with_index.to_h { |k, i| [k, i] }
  show "Hash[]", Hash[pairs]
  show "Hash[flat]", Hash[*pairs.flatten]
  show "Hash[h]", Hash[h]
  show "group_by", s.group_by { |k| k.size > 2 ? k : 0 }
  show "tally", (s + s).tally
  show "zip", s.zip((0...n).to_a, [1, 2]).to_h { |a, b, c| [a, [b, c]] }
  show "invert", h.invert
  show "select", h.select { |k, _| k != "k3" }
  show "filter_map", h.filter_map { |k, v| [v, k] if k != "k4" }.to_h
  show "reject", h.reject { |k, _| k == "k0" }
  show "transform_keys", h.transform_keys(&:to_sym)
  show "transform_keys hash", h.transform_keys({ "k1" => :one, "k2" => :one })
  show "transform_keys same", h.transform_keys { |k| k.size }
  show "transform_values", h.transform_values(&:size)
  show "merge", h.merge(s.to_h { |k| [k + "b", 1] })
  show "merge 2", h.merge({ "k1" => 1 }, { "z" => 2 })
  show "merge block", h.merge(s.to_h { |k| [k, 1] }, { "k2" => 5 }) { |k, a, b| "#{k}#{a}#{b}" }
  show "slice", h.slice("k5", "k1", "none", "k5", *s)
  show "except", h.except("k5", "none")
  show "compact", h.merge({ "k1" => nil }).compact
  show "sort_by", h.sort_by { |k, _| k }.to_h
  show "min_by", h.partition { |k, _| k > "k2" }[0].to_h
  show "freeze", h.freeze
  p h.is_a?(Hash), h.is_a?(Enumerable), h.instance_of?(Hash), h.respond_to?(:each), h.nil?, h.values_at("k1", "none", "k0"), h.dig("k1")
  p raised { h.fetch_values("k0", "none") }, h.fetch_values("none") { |k| k * 2 }, h.fetch("k0", 1), raised { h.fetch("none") }
  p h == s.reverse.to_h { |k| [k, k.upcase] }, h.eql?(pairs.to_h), h.hash == pairs.to_h.hash, h == h.merge({ "k0" => 1 }), h <= h.merge({ "q" => 1 }), h > h.merge({})
end

puts "== in place"
SIZES.each do |n|
  h = (0...n).to_h { |i| [i, -i] }
  r = h.replace((0...n + 1).to_h { |i| [i, i] })
  p r.equal?(h), h.size, h[0]
  a = []
  3.times { a << h.shift }
  p a, h.size, h.first, h.keys.last
  h.delete(5)
  h.delete_if { |k, _| k == 6 }
  h.merge!({ 7 => :seven, 100 => 1 }) { |_, o, w| [o, w] }
  h.update({ 101 => 1 }, { 102 => 2 })
  h[8] = :eight
  h.compact!
  h.reject! { |k, _| k == 9 }
  h.transform_values!(&:itself)
  h.transform_keys! { |k| k.is_a?(Integer) ? k + 1000 : k }
  p h.size, h[1008], h[1009], h[1101], h.to_a.last(2), h.any? { |_, v| v == 2 }, h.sum { |k, _| k }, h.min_by { |k, _| -k }, h.each_slice(20).map(&:size)
  h.clear
  p h, h.size, h.empty?, h.shift
end

puts "== with a default"
SIZES.each do |n|
  s = (0...n).map { |i| "k#{i}" }
  c = Hash.new(0)
  (s + s).each { |k| c[k] += 1 }
  show "count #{n}", c
  l = Hash.new { |h, k| h[k] = [] }
  s.each_with_index { |k, i| l[k] << i; l["all"] << i }
  p l.size, l.fetch("all", []).size, l.fetch("k1", 0), l.default_proc.nil?, l.keys.last
  q = Hash.new { |_, k| "no #{k}" }
  s.each { |k| q[k] = k }
  p q["zz"], q.size, q.fetch("zz", 1), q.dig("zz"), q.values_at("k0", "y"), q.to_a.size, q.to_h["zz"], q.dup["zz"], q.merge({ "a" => 1 })["zz"], q.select { true }["zz"], q.reject { false }["zz"]
  p q.key?("zz"), q.include?("k1"), q.count, q.length, q.empty?, q.any?, q.find { |k, _| k == "k1" }, q.map { |k, _| k }.size, q.each { }.equal?(q), q.each_with_index { }["zz"], q.compact["zz"]
  q.default = 5
  p q["zz"], q.default, q.default_proc
  q.default = nil
  p q["zz"], q.size
  q.default_proc = proc { |h, k| h.size }
  p q["zz"], q.delete("k1"), q.delete("k1"), q.size, q.shift, q["zz"]
  q.merge!({ "m" => 1 }, { "m2" => 2 })
  q.merge!({ "m" => 3 }) { |_, a, b| a + b }
  q.store("s", 1)
  q.delete_if { |k, _| k == "k2" }
  q.transform_values!(&:to_s)
  p q["zz"], q["m"], q.size, q == q.to_h, q.to_h == q, { a: q }[:a]["zz"], q.sort_by { |k, _| k }.first
  q.replace({ "r" => 1 })
  p q.size, q["zz"]
  q.clear
  p q.size, q["zz"], q
  m = { "x" => 1 }
  m.default = 3
  s.each { |k| m[k] = 1 }
  p m["zz"], m.size, { "b" => 1 }.merge(m)["zz"], Hash[m]["zz"]
end

puts "== keys"
k = (0...30).to_h { |i| [Key.new(i), i] }
p k[Key.new(3)], k.key?(Key.new(40)), k.merge((20...40).to_h { |i| [Key.new(i), :n] }).size, (k.to_a + k.to_a).to_h.size, k.invert[4], k.slice(Key.new(1)), k.transform_values { 1 }[Key.new(9)]
lists = (0...30).to_h { |i| [[i, "a"], i] }
p lists[[4, "a"]], lists.merge({ [4, "a"] => :x }).size, lists.group_by { |(i, _), _| [i % 26] }.size
n = Hash.new(0)
30.times { |i| n[[i % 28]] += 1 }
p n.size, n[[1]], n[[99]]
f = (0...30).to_h { |i| [i, :int] }.merge((0...30).to_h { |i| [i.to_f, :float] })
p f.size, f[1], f[1.0], f.select { |x, _| x == 1 }, f.to_a.to_h.size, f.key?(2.0)
g = Hash.new(:d)
30.times { |i| g[i] = :i; g[i.to_f] = :f }
p g.size, g[2], g[2.0], g[99]
m = Mine.new
30.times { |i| m[i] = i }
p m.class, m.extra, m.select { true }.class, m.merge({ 50 => 1 }).class, m.dup.extra, m[3], m.to_h.class, m.reject { true }.class
d = Mine.new { |h, x| x.to_s * 2 }
30.times { |i| d[i] = i }
p d[40], d.size, d.extra, d.merge({ 41 => 1 })[42], d.dup[42], d.key?(40), d.fetch(1), d.values_at(1, 77), d.empty?, d.compact.size
i = (0...30).to_h { |x| ["i#{x}", x] }
i.compare_by_identity
p i.size, i.compare_by_identity?
few = { 1 => :int }
few[1.0] = :float
few[2] = 2
p few, few[1], few[1.0], few[2.0], few.key?(2.0), few.size, few.merge({ 2.0 => :f, 1 => :i }), few == { 1 => :int, 1.0 => :float, 2 => 2 }, few.delete(1.0)
p few
zero = { 0.0 => 1 }
p zero[-0.0], zero[0], { 1 => 1 } == { 1.0 => 1 }, { 1 => 1 }.eql?({ 1.0 => 1 }), [1, 1.0, 1].tally, [1, 1.0].group_by(&:itself), { 1 => :a, 1.0 => :b }, { 1 => 2, 2.0 => 3 }.slice(1.0, 2.0, 2), { 1 => 2 }.fetch(1.0, :no)
