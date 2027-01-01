# prepend: a module once however often it's asked for, two with the same method, and their order
module P; def a = "P" + super; end
module Q; def a = "Q" + super; end
class C; def a = "C"; end
C.prepend(P)
C.prepend(Q)
p C.new.a
class E
  prepend P, Q
  def a = "E"
end
p E.new.a
class F
  prepend P
  prepend Q
  prepend P
  def a = "F"
end
p F.new.a
C.prepend(P)
p C.new.a
module Loud
  prepend P
  prepend Q
  def a = "loud"
end
class G
  include Loud
end
p G.new.a
class H
  def b(x, k: 1) = [x, k]
end
module One; def b(x, k: 1) = super(x + 1, k: k); end
module Two; def b(x, k: 1) = super + [:two]; end
H.prepend(One, Two)
p H.new.b(1), H.new.b(1, k: 5)
# a class and its subclass, each with a module prepended
module Ends; def f(x = 1) = "E(" + super + ")"; end
module Quotes; def f(x = 1) = "Q(" + super + ")"; end
class Top; prepend Ends; def f(x = 1) = "top#{x}"; end
class Mid < Top; def f(x = 1) = "mid" + super; end
class Low < Mid; prepend Quotes; def f(x = 1) = "low" + super; end
class Lower < Low; prepend Ends, Quotes; end
p Low.new.f(7), Mid.new.f, Lower.new.f
class << Top; prepend Ends; def f(x = 1) = "ctop#{x}"; end
class << Low; prepend Quotes; def f(x = 1) = "clow" + super; end
p Low.f(7), Top.f
