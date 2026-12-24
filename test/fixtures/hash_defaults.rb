# A missing key is answered by the class's own `default`, private or not, by
# one inherited, included or defined at run time, however it's read
class Dflt < Hash
  def default(k = nil) = "dflt #{k.inspect}"
end
class Child < Dflt
end
module Answers
  def default(k = nil) = "mod #{k.inspect}"
end
class Mixed < Hash
  include Answers
end
class Priv < Hash
  private

  def default(k = nil) = "priv #{k.inspect}"
end
class None < Hash
end
class Sup < Hash
  def default(k = nil) = [super, k]
end

def read(h, k) = h[k]

d = Dflt.new
d[:x] = nil
p d[:x], d[:y], read(d, :y), d.default, d.default(3), d.fetch(:x), d.key?(:y), d.size
p Child.new[1], Mixed.new[2], Priv.new[3], None.new[4], Sup.new[5]
p d.values_at(:x, :z), d.dig(:z), [:x, :q].map(&d.to_proc), d.send(:[], :s), d.to_a
p read([d, [7]].first, :y), read([7], 0), read({ y: 1 }, :y), read({}, :y)

# a class's own `default` comes before the hash's
p Child.new(5)[:a], None.new(5)[:a], None.new { |_, k| k.to_s * 2 }[:ab], Sup.new(5)[:a]

None.define_method(:default) { |k = nil| "run #{k.inspect}" }
p None.new[:a], read(None.new, :b)

# a plain Hash's
h = Hash.new(5)
h[:a] = 1
p h.values_at(:a, :b), h.dig(:b), [:a, :c].map(&h.to_proc), h.default(4), h.default
n = Hash.new({ in: 1 })
p n.dig(:any, :in), n.dig(:any, :out), n.dig(:any)
b = Hash.new { |_, k| [k] }
p b.values_at(1, 2), b.dig(3, 0), b.to_proc.call(4), b.default(5), b.default
p({}.values_at(1), {}.dig(1), {}.default(1))

# __FILE__ and __LINE__ start an argument list
def two(a, b = nil) = [a.class, b]
two __LINE__
p((two __FILE__, 1))
puts "#{two __FILE__, "a"} #{two __LINE__, 2}"
