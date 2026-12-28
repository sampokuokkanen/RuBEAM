def kw(**k) = p(k, k.size)
h = { a: 1, b: 2 }
kw(**h, a: 3)
kw(a: 0, **h)
kw(**h, **{ a: 5 })
def one(a:, **r) = p(a, r)
one(**h, a: 9)
def pos(x) = p(x, x.size)
pos(**h, a: 7)
kw(**h, a: h.delete(:a) + 1)
class K
  attr_reader :k
  def initialize(**k) = @k = k
end
p K.new(**h, b: 6).k
p({ **h, b: 8 })
x = :a
y = :a
kw(x => 1, y => 2)
kw("s" => 1, x => 2)
