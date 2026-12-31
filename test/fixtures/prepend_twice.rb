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
