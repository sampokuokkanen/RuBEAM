class A; def go(x) = [x.is_a?(Hash), x.is_a?(Array), x.is_a?(String), x.is_a?(A), x.is_a?(B), x.is_a?(StandardError), (Hash === x), (case x when A then 1 when B then 2 when Hash then 3 end)]; end
class B < A; end
class H < Hash; end
class HH < H; end
class L < Array; end
class S < String; end
class E < ArgumentError; end
class Hash; def foo = 1; end
R = Class.new(B)
Q = Class.new(HH)
T = Class.new(E)
module Mark; end; class O; end; o = O.new
o.extend(Mark)
b = B.new
b.extend(Mark)
[A.new, B.new, H.new, HH.new, L.new, S.new("x"), E.new, R.new, Q.new, T.new, {}, [], "s", nil, 1, o, b, Object.new, A].each { |x| p A.new.go(x) }
