# HashWithIndifferentAccess#dup and what copies through it (merge, with_indifferent_access)
require "active_support"
require "active_support/core_ext/hash/indifferent_access"
H = ActiveSupport::HashWithIndifferentAccess

a = H.new({ a: 1, "b" => { c: [{ d: 2 }] } })
b = a.dup
b[:a] = 5
b[:n] = 7
p a, b, b.class
c = a.merge(z: 1) { |*| raise }
p a.key?(:z), c, a.merge({ a: 3 }) { |k, x, y| [k, x, y] }
p a.with_indifferent_access.equal?(nil), a.with_indifferent_access == a

d = H.new(9).merge(q: 1)
p d[:nope], d.dup[:nope], d.dup.default
e = H.new { |h, k| "no #{k}" }
e[:x] = 1
p e.dup[:zz], e.dup

f = H.new(a: 1).freeze
g = f.dup
g[:b] = 2
p f, g

class Mine < H
  attr_accessor :note
  def initialize(*) = (super; @made = true)
end
m = Mine.new(a: 1)
m.note = "n"
n = m.dup
p n, n.class, n.note, n.instance_variables

w = H.new(a: 1)
w.instance_variable_set(:@seen, 1)
p w.dup.instance_variables, w.dup
p H.new.dup, H.new.merge({}), H.new(nil).dup.default
