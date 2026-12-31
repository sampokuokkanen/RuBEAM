# A subclass of Hash with more keys than a list of pairs is good for
class Names < Hash
  def fill(n)
    n.times { |i| self["k#{i}"] = i }
    self
  end

  def add(k, v) = self[k] = v
end

class Lower < Hash
  def [](k) = super(k.downcase)
  def []=(k, v)
    super(k.downcase, v)
  end
  def key?(k) = super(k.downcase)
  def fetch(k, *d) = super(k.downcase, *d)
  def default(k = nil) = k ? "no #{k}" : nil
end

h = Names.new.fill(40)
p h.class, h.size, h.length, h.count, h.empty?, h["k3"], h["none"], h.key?("k39"), h.include?("k40"), h.fetch("k5"), h.fetch("no", 1)
p h.keys.first(3), h.values.last(2), h.first, h.to_a.size, h.sum { |_, v| v }
begin
  h.fetch("none")
rescue KeyError => e
  p e.message, e.key
end
p h.dig("k4"), h.values_at("k1", "none", "k2"), h.slice("k1", "k2"), h.min_by { |_, v| -v }
p h.each { }.class, h.each_with_index { }.class, h.select { |_, v| v < 2 }.class, h.dup.class, h.merge("x" => 1).class, h.merge("x" => 1).size
p h.each { }.equal?(h), h.each_pair { } == h

# written on
h["k0"] = "first"
h["new"] = nil
p h.first, h.keys.last, h.size, h["new"], h.key?("new")
p h.delete("k1"), h.delete("k1"), h.size, h.keys.first(2), h.delete("zz") { |k| "no #{k}" }
p h.add("again", 1), h.size, h.store("s", 2), h["s"]
p h.shift, h.size, h.keys.first
h.reject! { |_, v| v.is_a?(Integer) && v > 4 }
p h, h.size
h.fill(40)
p h.size, h.delete_if { |k, _| k.end_with?("1") }.class, h.size
p h.transform_values(&:to_s).first(2), h.any? { |_, v| v == 7 }, h.find { |_, v| v == 7 }, h.sort_by { |_, v| v.to_i }.last

# equal, in another order and form
a, b = Names.new.fill(30), Names.new
29.downto(0) { |i| b["k#{i}"] = i }
p a == b, b == a, a.eql?(b), a == a.to_h, a.to_h == b, a.to_h.class, a != b, a.hash == b.hash
b["k3"] = 0
p a == b, a.merge(b)["k3"], a["k3"], b.merge(a)["k3"]
p({}.merge(a).size, { "z" => 1 }.update(a).size, Hash[a].class, Hash[a].size, { **a.transform_keys(&:to_sym) }.size, Names[a.to_h].size, Names[a].class)
c = Names.new
c["old"] = 1
p c.replace(a).size, c.class, c == a, c.update(b)["k3"], c.clear.size, c.empty?

# with a default
d = Names.new.fill(30)
d.default = 5
p d["none"], d["k2"], d.size, d.default
d = Names.new { |hash, k| "made #{k}" }
d.fill(30)
p d["none"], d["k2"], d.size

# what gives the object itself, or its class
p d.each_with_index { }.class, d.each_slice(2) { }.class, d.reverse_each { }.class, d.merge({ "z" => 1 })["q"], d.compact.class
small = { a: 1 }
p small.each_with_index { }, small.each_slice(1) { }, small.reverse_each { }, small.each_entry { }
e = Hash.new(5)
p e.each { }["x"], e.each_with_index { }["x"], e.reverse_each { }["x"], e.merge({ b: 1 })["x"]

# copies, at sizes on both sides
class Noted < Hash; attr_accessor :note; end
[0, 3, 24, 25, 60].each do |size|
  h = Noted.new
  size.times { |i| h[i] = i }
  h.note = size
  copies = [h.dup, h.clone, h.merge({ q: 1 }), h.merge, h.merge({ 1 => :x }, h) { |_, a, b| [a, b] }, h.compact]
  p copies.map(&:class).uniq, copies.map(&:note).uniq, copies.map(&:size), copies[2][:q], copies[4][1]
  copies[0][:mine] = 1
  p h.key?(:mine), h.first, h.any?, h.default, h.keys.last, h.values.last, h.fetch(:no) { |k| k }, h.fetch(:no, 2), h.each { } == h
  h[:none] = nil
  p h.compact.class, h.compact.size, h.compact.note
end
begin
  Noted.new.merge(1)
rescue TypeError => e
  p e.message
end
shrunk = Noted.new
30.times { |i| shrunk[i] = i }
shrunk[1.0] = :float
10.times { |i| shrunk.delete(29 - i) }
p shrunk.size, shrunk[1], shrunk[1.0], shrunk.delete(1.0), shrunk[1], shrunk.size

# its own methods over Hash's
l = Lower.new
30.times { |i| l["Key#{i}"] = i }
p l["KEY7"], l["none"], l.key?("KEY8"), l.key?("x"), l.fetch("KEY9"), l.fetch("X", :d), l.size, l.keys[1]
p l.dig("KEY1"), l.values_at("KEY1", "key2")
l["KEY7"] = :changed
p l["key7"], l.size, l.keys[7]

# 1 and 1.0, objects and Arrays as keys
n = Names.new
30.times { |i| n[i] = i }
n[1.0] = :float
n[[1, 2]] = :list
p n[1], n[1.0], n[[1, 2]], n.key?(2.0), n.size
id = Names.new
id.compare_by_identity
id[:a] = 1
p id[:a], id.compare_by_identity?, id.size, id.class
sym = Names.new
30.times { |i| sym[:"s#{i}"] = i }
p sym.frozen?, sym.inspect[0, 30], sym.to_s.size, Marshal.load(Marshal.dump(a)) == a, Marshal.load(Marshal.dump(a)).class
def opts(**o) = o.size
p opts(**sym)
