# super changing an argument: the caller's variable sees it
class A
  def opts!(sql, o)
    sql << " null" if o[:null]
    sql
  end
  def add(list, x: 1) = list << x
end
class B < A
  def opts!(sql, o)
    sql << " collate" if o[:c]
    super
    sql << ";"
  end
  def add(list, x: 1)
    list << :b
    super
  end
end
class C < B
  def opts!(sql, opt)
    super(sql, opt)
    sql << "!"
  end
  def col(o)
    s = +"x"
    opts!(s, o)
    s
  end
  def adds
    l = []
    add(l, x: 5)
    add(l)
    l
  end
end
p C.new.col({ null: true, c: true }), C.new.col({}), C.new.adds
module M
  def opts!(sql, o)
    super
    sql << "m"
  end
end
class D < C
  include M
  def opts!(sql, o)
    sql << "d"
    super
  end
end
p D.new.col({ null: true })
module Fwd
module A; def f(*a, **k) = [a, k]; end
module B; def f(*) = super + [:b]; end
module C; def f(*, **) = super + [:c]; end
module P; def f(a, *r, z) = super + [:p]; end
class K1; include A; include B; end
class K2; include A; include C; end
class K3; include A; include P; end
class K4; include A; include B; def f(*, **) = super + [:o]; end
p K1.new.f(1, 2), K2.new.f(1, k: 2), K3.new.f(1, 2, 3, 4), K4.new.f(7)
end
