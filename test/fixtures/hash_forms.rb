# A Hash answers the same on both sides of the size where it's kept as a map (24 keys: Values.mh), however it was made
def all(**o) = o
def last(h) = h
def missing(h)
  format("%{nope}", h)
rescue KeyError => e
  e.message
end
class SK < String; end
class Conv
  def initialize(h) = @h = h
  def to_hash = @h
end
class Own < Hash; end

[3, 24, 25, 40].each do |n|
  puts "-- #{n}"
  h = (0...n).to_h { |i| [:"k#{i}", i] }
  s = h.transform_keys(&:to_s)
  d = Hash.new(0).merge(h)
  o = Own.new.merge(h)
  # nil when nothing changed
  [h, s, d, o].each { |x| p [x.reject! { false }, x.select! { true }, x.filter! { true }, x.compact!].map(&:nil?) }
  i = 0
  i += 1 while i < 5 && h.reject! { |_, v| v > 1000 }
  p i
  c = h.dup
  p c.reject! { |_, v| v == 0 }.size, c.select! { |_, v| v != 1 }.size, c.size
  # as a key
  big = { h => :found }
  p big[h], big.fetch(h, :no), big.key?(h), big.values_at(h), big.dig(h), big.slice(h).size, big.except(h).size, big.assoc(h)&.last
  p [[h, 1]].to_h[h], [h].include?(h), big.delete(h), big.size
  memo = {}
  3.times { memo.fetch(h) { memo[h] = memo.size } }
  p memo.size
  # made in other ways
  grown = {}
  h.each { |k, v| grown[k] = v }
  less = h.merge({ z: 1 })
  less.delete(:z)
  made = [h, all(**h), { **h }, grown, less, h.select { true }, h.to_a.to_h, h.dup, h.merge({}), last(**h), send(:all, **h), h.slice(*h.keys)]
  p made.uniq.size, made.map { |x| big.merge({ x => 1 }).size }.uniq, made.group_by(&:itself).size, made.all? { |x| x == h && x.eql?(h) && x.hash == h.hash }, [h] - made, made.tally.values
  p made.map { |x| [x] }.uniq.size, made.map { |x| { in: x } }.uniq.size
  # given to other methods
  p format("%{k1} %<k2>03d", h), "%{k1}" % h, format("%{k1}", d), format("%{k1}", o)
  p missing(h), format("%{nope}", Hash.new("default").merge(h))
  p({ a: 1 }.merge(Conv.new(h)).size, { a: 1 }.update(Conv.new(h)).size, { **Conv.new(h) }.size)
  p "abc hello".tr(("a".."z").first(n > 26 ? 26 : n).to_h { |x| [x, x.upcase] })
  p s.key?(SK.new("k1")), s.include?(SK.new("nope"))
  # keys that are numbers
  f = (1..n).to_h { |i| [i, i] }.merge({ 0.0 => :z }).select { true }
  p f[-0.0], f[0.0], f[0], f.key?(-0.0), f.merge({ -0.0 => :y }).size, f.merge(f.to_h { |k, v| [k == 0.0 ? -0.0 : k, v] }).size
  f[-0.0] = :w
  p f.size, f[0.0], f.delete(-0.0), f.size
  p [*(1..n), 0.0, -0.0].each_with_index.to_h { |x, i| [x, i] }.size
  g = f.merge({ 1.0 => :float, [1] => :i, [1.0] => :f, (1..2) => :ri, (1.0..2.0) => :rf })
  p g[1], g[1.0], g[[1]], g[[1.0]], g[1..2], g[1.0..2.0], g.size, g.assoc(1.0), g.assoc([1.0]), g.assoc(:none)
  g[[1.0]] = :f2
  g[1.0] = :float2
  p g[[1]], g[[1.0]], g[1], g[1.0], g.delete([1.0]), g[[1]], g[[1.0]], g.size
  # by identity
  ci = Hash.new(0).compare_by_identity
  p Hash.new.compare_by_identity.compare_by_identity?, Hash.new { |x, k| x[k] = [k] }.merge!({ a: 1 })[:b]
  n.times { |i| ci[:"k#{i}"] += 1 }
  ci.reject! { false }
  ci.select! { true }
  p ci.size, ci[:k1], ci[:none], ci.compare_by_identity?
  # a block, in place and not
  p h.merge({ k1: 10, new: 5 }) { |k, a, b| [k, a, b] }.values_at(:k1, :new), h.merge(h, { k0: 7 }) { |_, a, b| a + b }.values.sum
  t = h.dup
  5.times { |i| t.merge!({ "k#{i}": 1, "n#{i}": 1 }) { |_, a, b| a + b } }
  p t.size, t.values.sum
  # compared, and keys in bulk
  p h <= t, t >= h, h < h, h <= h.dup, h > { k1: 1 }, h.transform_keys({ k0: :a, k1: :b }).keys.first(3), h.except(*h.keys.drop(2)), t.except(*h.keys).keys
  # a queue
  q = h.dup
  q.keys.each { |k| q.delete(k); q[:"again_#{k}"] = 1 if k == :k0 }
  p q
end

BIG = { k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7, k8: 8, k9: 9, k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15, k16: 16,
        k17: 17, k18: 18, k19: 19, k20: 20, k21: 21, k22: 22, k23: 23, k24: 24, k25: [1, { a: 2 }] }
made = BIG.to_a.to_h
p({ BIG => 1 }[made], { made => 1 }[BIG], BIG == made, [BIG, made].uniq.size, BIG[:k25], BIG.size, BIG.first, BIG.keys.last)
def table(x)
  { a: x, b: 1, c: 2, d: 3, e: 4, f: 5, g: 6, h: 7, i: 8, j: 9, k: 10, l: 11, m: 12, n: 13, o: 14, p: 15, q: 16, r: 17, s: 18, t: 19, u: 20, v: 21, w: 22, x: 23, y: 24, z: x }
end
p table(1) == table(1), { table(1) => :one }[table(1)], table(3)[:z], table(2).sum { |_, v| v }
# options handed on, when there are any
def given(*a, **o) = yield(*a, **o)
def handed(...) = given(...)
p given(1) { |*x| x }, given(1, k: 2) { |*x| x }, given { |*x| x }, given(**{}) { |*x| x }, handed(1, 2) { |*x| x }, handed(1, z: 2) { |*x| x }
p given(1, **BIG) { |*x| x.last == BIG }, given(**BIG) { |x| { x => 1 }[BIG] }, given(1, k: 2) { |a, k: 0| [a, k] }, given([1, 2]) { |a, b| [a, b] }
P = Struct.new(:a, :b)
p P.new(1, BIG).to_h[:b] == made, [P.new(1, BIG), P.new(1, made)].uniq.size
# assoc compares with ==, in every kind of hash
p({ 2.0 => 1 }.assoc(2), (0..40).to_h { |i| [i, i] }.assoc(7.0), { 1 => 2 }.compare_by_identity.assoc(1.0), Hash.new { 7 }.assoc(1))
