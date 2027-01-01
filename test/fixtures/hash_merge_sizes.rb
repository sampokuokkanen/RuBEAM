# merge and merge! of Hashes of every size: the order, the later value, keys that are eql?
class Key
  attr_reader :n
  def initialize(n) = @n = n
  def eql?(other) = other.is_a?(Key) && n == other.n
  def hash = n.hash
  def inspect = "k#{n}"
end
def pairs(range, tag) = range.to_h { |i| [i.odd? ? "s#{i}" : :"y#{i}", "#{tag}#{i}"] }
[0, 1, 7, 12, 24, 25, 40].each do |a|
  [0, 1, 7, 8, 13, 30].each do |b|
    x = pairs(0...a, "a")
    y = pairs((a / 2)...(a / 2 + b), "b")
    m = x.merge(y)
    z = pairs(0...a, "a")
    z.merge!(y)
    puts "#{a} #{b} #{m.size} #{m == z} #{x.size} #{m.keys.join(",")} #{m.values.join(",")}"
    w = x.merge(y) { |k, old, new| "#{old}+#{new}" }
    puts w.values.join(",") if b == 13
  end
end
ks = (0...30).to_h { |i| [Key.new(i), i] }
p ks.merge((20...40).to_h { |i| [Key.new(i), -i] })
p (0...5).to_h { |i| [[i, "x"], i] }.merge((3...30).to_h { |i| [[i, "x"], -i] }).size
big = (0...30).to_h { |i| [i, i] }
p big.merge({ 1 => :a }, { 2 => :b, 40 => :c }, {}), big.merge, big.size
d = Hash.new { |h, k| k }
30.times { |i| d[i] = i }
p d.merge(pairs(0...10, "q"))[:none], d.merge({}).size
f = pairs(0...30, "a").merge(pairs(0...30, "b"))
f.delete("s3")
p f.first, f.size, f.to_a.last
p [[1, 2], [1, 3], [2, 4]].to_h, big.to_a.push([3, :x]).to_h[3]
class Headers < Hash; end
g = Headers.new
30.times { |i| g[i] = i }
p g.merge({ 50 => 1 }).class, g.merge!(pairs(0...12, "h")).size, g.class
e = Hash.new(7)
30.times { |i| e[i] = i }
e.merge!(pairs(0...12, "h"))
p e[:none], e.size, e.merge({})[:none]

# 1 and 1.0, two keys
floats = (0...10).to_h { |i| [i.to_f, :f] }
[3, 20, 30].each do |n|
  m = (100...100 + n).to_h { |i| [i, i] }.merge((0...30).to_h { |i| [i, i] }).merge(floats)
  one = 1.0
  p m.size, m[1.0], m[one], m[1], m.fetch(one), m.keys.include?(1.0), m.to_a.last, m.keys.last
end

# what's merged is asked for its to_hash once
class Counted
  @@n = 0
  def to_hash = (@@n += 1; { a: @@n })
end
c = Hash.new(7)
p Hash.new(7).merge(Counted.new), c.merge!(Counted.new), c[:none], { c: 1 }.merge(Counted.new)

# 1.0 and 1 in a Hash with a default
d = Hash.new(7)
24.times { |i| d["k#{i}"] = i }
d[1.0] = :old
p d.merge({ 1 => :new })[1], d.merge!({ 1 => :newer })[1], d[:none]
