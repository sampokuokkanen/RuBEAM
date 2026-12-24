# What Array() and flat_map take apart, and what they leave whole
class Lit < String
  attr_reader :r
  def initialize(s, r: false)
    @r = r
    super(s)
  end
end
class Items < Array; end
class Listed
  def to_ary = [1, 2]
end
l = Lit.new("x", r: true)
a = Array(l)
p a.first.class, a.first.r
f = [l].flat_map { |x| x }
p f.first.class, f.first.r
p [1, 2].flat_map { |x| nil }
p [1].flat_map { |x| { a: x } }
p [1].flat_map { |x| (x..3) }
p [1].flat_map { |x| [x, [x]] }
p [1].flat_map { |x| Items.new([x, 2]) }
p [1].flat_map { |x| Listed.new }
p({ a: 1 }.flat_map { |k, v| nil })
p({ a: 1 }.flat_map { |k, v| [k, v] })
p({ a: 1 }.flat_map { |k, v| { k => v } })
p((1..2).flat_map { |x| (x..2) })
p((1..2).flat_map { |x| x.odd? ? [x] : nil })
p [3, 4].each_with_index.flat_map { |x, i| { i => x } }
p Array(nil), Array({ a: 1 }), Array(1..3), Array("s"), Array([1]), Array(Items.new([1]))
