# A constant's value that uses the file's local variables, also from a lambda or a block.
x = [1]
L = -> { x }
p L.call
class A; def run(b) = b; end
H = { "k" => ->(c) { c.run(x) } }
p H["k"].call(A.new)
z = 5
M = proc { |z| z + 1 }
p M.call(1), z
N = [1, 2].map { |i| i + z }
p N
Q = [3].each_with_object([]) { |i, acc| t = i + z; acc << t }
p Q
E = lambda { |a, b = z| [a, b, z] }
p E.(1), E.(1, 2)
B = Class.new do
  define_method(:hi) { |n| "#{n} #{x}" }
end
p B.new.hi("a")
G = (g = 3; -> { g })
p G.call, g
I = [1].map { [2].map { |j| j + z } }
p I
D = Hash.new { |h, k| h[k] = k + z }
p D[1]
S = z > 3 ? -> { z } : nil
p S.call
W = -> { u = 4; u + z }
p W.call
X2 = ->((a, b), *c, z: 1, &d) { [a, b, c, z] }
p X2.call([1, 2], 3), X2.call([1, 2], z: 0)
Z2 = { x:, f: -> { { z: } } }
p Z2[:x], Z2[:f].call
R2 = -> { "#{x} #{z}" }
p R2.call
begin
  w = 3
  F = -> { w }
end
p F.call
if true
  v = 4
  T = -> { v }
end
p T.call
module Foo
  u = 6
  U = -> { u }
  def self.go = U.call
end
p Foo.go
o = 9
module Foo; end
Foo::V = -> { o }
p Foo::V.call
# (a name the file uses only later is another variable)
OWN = -> { later = 3; later }
later = 1
p OWN.call, later
