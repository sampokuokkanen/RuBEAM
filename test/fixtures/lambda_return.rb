class A
  define_method(:dm) { |n| return :big if n > 2; :small }
  L = ->(n) { return :neg if n < 0; :pos }
  def initialize = @n = 1
  def inst = instance_exec(3, &->(k) { return k + @n if k > 1; 0 })
  def mut
    f = ->(n) { return n * 2 if n > 1; 0 }
    @n = f.call(4)
    [@n]
  end
  def pr = proc { return 7 }.call + 1
  def nest
    f = -> { g = -> { return 1 }; [g.call, 2] }
    [f.call]
  end
  def wh = [->(n) { while true; n += 1; return n if n > 5; end }.call(1)]
end
a = A.new
p a.dm(5), a.dm(1)
p A::L.call(-1), A::L.(1)
p a.inst
p a.mut
p a.pr
p a.nest
p a.wh
def m; f = lambda { |n| return 1 if n > 2; 3 }; a = f.call(5); [a]; end
def m2; f = ->(n) { return 1 if n > 2; 3 }; a = f.call(5); [a]; end
def m3; f = ->(n) { [1, 2].each { |x| return x }; 3 }; a = f.call(5); [a]; end
def m4; [1, 2].each { |x| return x }; 3; end
def m5; x = 0; f = ->(n) { return n * 2 }; [1, 2].map(&f); end
def mk = ->(n) { return n + 1 }
p m
p m2
p m3
p m4
p m5
p mk.call(1)
# `return` in a block of a lambda in a method that changes self
class Counter
  def initialize = @n = 0
  attr_reader :n
  def bump
    f = lambda { |xs| xs.each { |x| return x if x > 1 }; nil }
    @n += f.call([1, 2, 3])
    return :none if @n == 0
    @n
  end
end
c = Counter.new
p c.bump, c.bump, c.n
