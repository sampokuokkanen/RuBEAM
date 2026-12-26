# `f(io, io.next)`: a method is given the object as the later arguments left it
def f(a, b) = [a, b]
def k(a:, b:) = [a, b]
def append(a, x) = a << x
def go
  a = [1, 2]; p f(a, a.pop)
  a = [1, 2]; p k(a: a, b: a.pop)
  a = [1, 2]; p f(a, a = 3)
  a = [1, 2]; p f(a, (a += [3]; 1))
  a = [1, 2]; p f(a.size, a.pop)
  a = [1, 2]; p f(a.dup, a.pop)
  a = [1, 2]; p f(a.pop, a)
  a = [1, 2]; b = yield(a, a.pop); p b
  a = [1, 2]; c = ->(x, y) { [x, y] }; p c.call(a, a.pop)
  a = [1, 2]; p [0].push(a, a.pop)
  a = [1, 2]; append(a, a.shift); p a
end
go { |x, y| [x, y] }

class Reader
  attr_reader :at
  def initialize(s) = (@s = s; @at = 0)
  def next
    @at += 1
    @s[@at - 1]
  end
end

class Parser
  def initialize(s) = @io = Reader.new(s)
  def list(io, n) = Array.new(n) { io.next }
  def go = [list(@io, @io.next), @io.at]
  def bump = @n = (@n || 0) + 1
  def mine(me, n) = [me.n, n]
  attr_reader :n
  def own = mine(self, bump)
end
p Parser.new([2, :a, :b, :c]).go, Parser.new([]).own
