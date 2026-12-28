# Hashes written out with distinct keys are built as they are; any other key by key.
x = 0
h = { a: (x += 1), "b" => (x += 1), 3 => (x += 1), c: { d: x } }
p h, h.keys, h[:c]
k = :a
p({ a: 1, k => 2, b: 3 }, { **h, a: 9 }, { a: 9, **h, z: 1 }, {})
def f(**o) = o
p f(a: 1, b: 2), f(**h.slice(:a)), f("s": 1)
h2 = { a: 1, b: 2 }; h2[:c] = 3; h2.delete(:a); p h2
class K; def initialize(v) = @v = v; def eql?(o) = true; def hash = 1; end
p({ K.new(1) => 1, K.new(2) => 2 }.size)
big = { a1: 1, a2: 2, a3: 3, a4: 4, a5: 5, a6: 6, a7: 7, a8: 8, a9: 9, a10: 10, a11: 11, a12: 12, a13: 13, a14: 14, a15: 15, a16: 16, a17: 17, a18: 18, a19: 19, a20: 20 }
big[:a21] = 1; p big.size, big[:a7], big.sum { |_, v| v }
p({ nil => 1, true => 2 }, { "a" => 1, a: 2, 1 => 3 }.size)
# in a loop, each is its own
hs = 3.times.map { |j| z = { j: j, l: [] }; z[:l] << j; z }
p hs
