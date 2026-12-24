# An object's own ==, eql? and hash, in arrays, hashes and sets
class V
  attr_reader :id, :x
  def initialize(id, x) = (@id = id; @x = x)
  def ==(o) = o.is_a?(V) && o.id == id
  alias eql? ==
  def hash = id.hash
end
a, b, c = V.new(1, :a), V.new(1, :b), V.new(2, :c)
p a == b, a != b, a.eql?(b), a.hash == b.hash
p [a] == [b], [a] != [b], [[a]] == [[b]], [a].eql?([b]), [a] == [c]
p [a, c].include?(b), [c, a].index(b), [c, a, a].rindex(b), [c, a].find_index(b), [a, c].member?(b)
p [a, b, c].count(b), [a, c].delete(b)&.id, ([a, c] - [b]).size, ([a, c] & [b]).size, ([a] | [b, c]).size
p [a, b, c].uniq.size, [[1, a]].assoc(1) == [1, b]
p({ k: a } == { k: b }, { a => 1 } == { b => 1 }, { a => 1 }[b], { k: a }.value?(b), { k: a }.key(b))
p [a, b].tally.size, [a, b, c].group_by(&:itself).size, [a] <=> [b], [a, 1].include?(1)
x = [c, a]; x.delete(b); p x.size
p [a, b, c].each_with_index.find { |v, i| v == b }&.last, [a, c].none?(b), [a, c].any?(b), [b].difference([a]).size
p (case [a] when [b] then :hit else :miss end)
class W; def initialize(x) = @x = x; end
w = W.new(1)
p [w].include?(w), [w] == [w]
S = Struct.new(:v); p S.new(a) == S.new(b)
def eqs(l, r) = l == r
p eqs([a], [b]), eqs([1], [1]), eqs("a", "a")
class V; def inspect = "V#{id}#{x}"; end
def v(i, x = :a) = V.new(i, x)
h = {}
h[v(1)] = 1; h[v(1, :b)] = 2; h[v(2)] = 3
p h, h.size, h[v(2, :z)], h.fetch(v(1, :q)), h.fetch(v(9), :none), h.key?(v(1, :c)), h.include?(v(7))
p h.delete(v(1, :zz)), h, h.delete(v(5)), h.dig(v(2, :y)), h.values_at(v(2, :y), v(3))
big = {}
40.times { |i| big[v(i)] = i }
p big.size, big[v(30, :b)], big.key?(v(39, :b)), big.key?(v(40)), big.fetch(v(3, :c)), big.fetch(v(77), nil)
big[v(5, :new)] = :five
p big.size, big[v(5)], big.keys[5], big.delete(v(6, :g)), big.size
p big.merge({ v(7, :m) => :seven })[v(7)], big.slice(v(1, :b), v(2, :c)).size, big.except(v(1, :b)).size
ks = [[v(1), :x], [v(2), :y]]
g = { [v(1), :x] => 1, [v(2), :y] => 2 }
p g[[v(1, :b), :x]], g[[v(1, :b), :y]], g.key?([v(2, :q), :y])
i = {}.compare_by_identity
i[v(1)] = 1; i[v(1, :b)] = 2
p i.size, i.compare_by_identity?, {}.compare_by_identity?, i.key?(v(3))
d = Hash.new { |hh, k| hh[k] = [] }
d[v(1)] << 1; d[v(1, :b)] << 2; d[v(2)] << 3
p d
p [v(1), v(1, :b), v(2)].tally.values, [v(1), v(2), v(1, :c)].uniq(&:itself).size, [v(1), v(2)].to_h { |x| [x, 1] }[v(2, :g)]
p [v(1), v(1, :b)].group_by(&:itself).values.map(&:size), [[v(1), 2]].hash == [[v(1, :b), 2]].hash
s = Set.new([v(1), v(2)]); p s.include?(v(1, :z)), s.size, (s << v(2, :k)).size, (s | [v(1, :g), v(3)]).size, (s & [v(1, :g)]).size, s == Set[v(1, :b), v(2, :b)]
p s.delete(v(1, :o)).size
p({ a: [v(1)] } == { a: [v(1, :b)] }, { a: 1, b: 2 } == { b: 2, a: 1 }, { a: 1 } == { a: 1.0 }, { 1 => 1 } == { 1.0 => 1 }, [1] == [1.0], [1].eql?([1.0]))
class NoHash; def initialize(x) = @x = x; def ==(o) = true; end
p [NoHash.new(1)].include?(NoHash.new(2)), [NoHash.new(1), NoHash.new(2)].uniq.size
p [1, "a", nil, :b].include?(nil), [nil] == [false], ["a"].index("a"), [[1, [2]]].include?([1, [2]])
class H2 < Hash; end
z = H2.new; z[v(1)] = 5; p z[v(1, :b)], z.key?(v(1, :c)), z.size
h = { "a" => 1 }
h.compare_by_identity
p h.compare_by_identity?, h.size, h.compare_by_identity.size
p Hash[h].compare_by_identity?

h.replace({ b: 1 }); p h.compare_by_identity?, h
h[:c] = 2; p h, h.map { |k, v| v }, h.to_a, h.merge({ d: 3 }), h == { b: 1, c: 2 }
