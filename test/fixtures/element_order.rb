class C
  attr_reader :n
  def initialize = @n = 0
  def up!
    @n += 1
    true
  end
  def update(v)
    @n = v
    true
  end
end
def pair(a, b, k: nil) = [a, b, k]
c = C.new
p [c.up!, c.n]
p [c.update(5), c.n, c.up!, c.n]
p pair(c.up!, c.n, k: c.n)
h = { a: c.up!, b: c.n }
p h
a = []
p [a.push(1).size, a.size, a.push(2).size, a]
p "#{c.up!} #{c.n}"
show = lambda { d = C.new; [d.update(3), d.n] }
p show.call
def blk = yield
p(blk { d = C.new; [d.update(4), d.n] })
x = 1
p [x += 1, x, x]
p c.up! && c.n
p [[c.up!, c.n], c.n]
