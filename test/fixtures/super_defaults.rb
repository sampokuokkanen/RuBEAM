module S
  def sid(expires_in: nil, purpose: nil) = [expires_in, purpose]
end
class A
  include S
  def sid(purpose: :blob, expires_in: nil)
    super
  end
end
class B
  def m(a, b = 2, *r, k: 1, **o) = [a, b, r, k, o]
end
class C < B
  def m(a, b = 5, *r, k: 9, **o)
    super
  end
end
p A.new.sid, A.new.sid(expires_in: 3), C.new.m(1), C.new.m(1, 2, 3, k: 4, z: 5)
module T
  extend self
  def x(k: 1) = k
end
class D
  include S
  def sid(purpose: :d, expires_in: nil)
    purpose = :changed
    super
  end
end
p D.new.sid
class C1
  def m(a, b = 2) = [a, b]
end
class C2 < C1
  def m(a, b = 5) = super
end
class K1
  def m(k: 1, j: 2) = [k, j]
end
class K2 < K1
  def m(k: 9, j: 8) = super
end
class K3 < K1
  def m(j: nil, k: 9, **o)
    super
  end
end
module Mo
  def self.included(b) = b.extend(Cl)
  module Cl
    def f(id, purpose: nil, on: nil) = [id, purpose, on]
  end
  def s(ex: nil, at: nil, purpose: nil) = [ex, at, purpose]
end
class Mc
  include Mo
  def s(purpose: :blob_id, ex: nil, at: nil)
    super
  end
end
p C2.new.m(1), K2.new.m, K3.new.m, Mc.new.s, Mc.new.s(at: 1)
