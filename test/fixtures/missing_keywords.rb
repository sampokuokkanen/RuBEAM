# keywords reach method_missing as keywords
class P
  def method_missing(n, *a, **o) = [n, a, o]
  def respond_to_missing?(*) = true
end
class Q < P; end
x = P.new
p x.foo(1, a: 2)
p x.foo(a: 2)
p x.public_send(:bar, 1, a: 2)
p [x].map { |y| y.baz(1, a: 2) }
def go(o) = o.qux(1, a: 2)
p go(x), go(Q.new)
h = {b: 1}
p x.foo(**h), x.foo(1, h)
class Text < String
  def method_missing(n, *a, **o) = [:text, n, a, o]
end
t = Text.new("abc")
p t.nothing(1, z: 2), t.upcase, t.sub("a", "b")
