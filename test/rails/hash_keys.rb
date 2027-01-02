# Hash#symbolize_keys and stringify_keys
require "active_support"
require "active_support/core_ext/hash"
h = { "a" => 1, b: 2, "c d" => 3, 4 => 5, nil => 6, "b" => 7, 1.5 => 8, [1] => 9 }
p h.symbolize_keys, h.stringify_keys, h
p({}.symbolize_keys, { a: 1 }.symbolize_keys, { "a" => 1 }.stringify_keys, { a: 1, "a" => 2 }.symbolize_keys, { a: 1, "a" => 2 }.stringify_keys)
big = (1..40).to_h { |i| ["k#{i}", i] }
p big.symbolize_keys, big.symbolize_keys.stringify_keys == big, big.symbolize_keys.keys.last
d = Hash.new(5).merge("a" => 1)
p d.symbolize_keys[:zz], d.stringify_keys["zz"], d.symbolize_keys
class Own
  def initialize(n) = @n = n
  def to_sym = :"own#{@n}"
  def to_s = "s#{@n}"
  def inspect = "O#{@n}"
  def hash = @n.hash
  def eql?(o) = o.is_a?(Own) && o.to_s == to_s
end
class Loud
  def to_sym = raise("no")
  def to_s = "loud"
  def inspect = "L"
end
p({ Own.new(1) => 1, Loud.new => 2, "x" => 3 }.symbolize_keys, { Own.new(1) => 1, Loud.new => 2, x: 3 }.stringify_keys)
h.symbolize_keys!
p h
h.stringify_keys!
p h
class Sub < Hash; end
s = Sub.new
s["a"] = 1
p s.symbolize_keys, s.symbolize_keys.class, s.stringify_keys.class
w = ActiveSupport::HashWithIndifferentAccess.new("a" => 1, b: 2)
p w.symbolize_keys, w.symbolize_keys.class, w.stringify_keys.class, w.to_options
i = {}.compare_by_identity
i["a"] = 1
p i.symbolize_keys, i.symbolize_keys.compare_by_identity?
r = { a: 1 }.symbolize_keys
r[:b] = 2
p r, { "" => 1 }.symbolize_keys, { "é" => 1 }.symbolize_keys, { true => 1 }.stringify_keys
