# a block given to a lambda or proc goes to its &blk parameter
l = ->(x, &b) { b ? b.call(x) : :none }
p l.call(1) { |x| x + 1 }, l.(1) { |x| x + 2 }, l.call(3), l.(4, &:to_s), l.call(6, &nil)
k = proc { |&b| b.call }
p k.call { 7 }
def w(l) = [1].map { |v| l.call(v) { |x| x * 10 } }
p w(l), l.call(1)
m = ->(a, b = 2, *r, k: 0, &blk) { [a, b, r, k, blk&.call] }
p m.call(1) { :b }, m.call(1, 5, 6, k: 3) { :c }, m.call(1, k: 3)
ignores = ->(x) { x }
p ignores.call(1) { 2 }

class D
  define_method(:dm) { |a, &b| b ? b.call(a) : a }
  %w[x y].each { |n| define_method("go_#{n}") { |a, &b| [n, b.call(a)] } }
end
p D.new.dm(4) { |x| x + 1 }, D.new.dm(4), D.new.go_x(1) { |x| x + 1 }
