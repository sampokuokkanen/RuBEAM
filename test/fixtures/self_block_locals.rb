# Blocks run with another self (instance_exec): locals around them, next, return, and nesting.
class M; def draw(&b) = instance_exec(&b); def get(x) = x; def add(x) = (@l ||= []) << x; end
t = 0
M.new.draw { t += get(2) }
p t
t = 0
M.new.draw { t += 1 }
p t
def f(m)
  m.draw { return get(1) }
  2
end
p f(M.new)
def collect(m)
  list = []
  m.draw { list << get(1); add(2) }
  list
end
p collect(M.new)
class H
  attr_reader :a
  def initialize(m, early)
    @a = 1
    m.draw { return get(2) if early; add(1) }
    @a = 3
  end
  def go(m)
    @a += 10
    m.draw { [1, 2].each { |i| return get(i) if get(i) == 2 } }
    @a = 0
  end
  def deep(m)
    m.draw { add(1); draw { add(2); return get(:deep) } }
    :no
  end
end
h = H.new(M.new, true)
p h.class, h.a, H.new(M.new, false).a, h.go(M.new), h.a, h.deep(M.new)
def skip(m)
  n = 0
  r = m.draw { n += 1; next get(:nx) if get(true); n += 5 }
  [n, r]
end
p skip(M.new)

class M
  def scope(n)
    add([:in, n])
    r = yield n
    add([:out, n])
    r
  end
  def twice = [yield(1), yield(2)]
end
m = M.new
total = 0
r = m.draw do
  scope :a do |a|
    scope :b do |b|
      add [a, b]
      twice { |i| total += i; add total }
      scope(:c) { next :nx if get(true); add :never }
      scope(:d) { scope(:e) { scope(:f) { |f| add f; total += 1; get(:deep) } } }
    end
  end
end
p r, total, m.draw { @l }
