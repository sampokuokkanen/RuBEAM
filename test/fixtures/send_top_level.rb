# send and method reach methods at the top of a file, and Kernel's functions, from any object
def hello(a, b = 2) = "hi #{a} #{b}"
def with_block = yield(3)
p send(:hello, 1), __send__(:hello, 1, 5)
p send(:with_block) { |x| x * 2 }
m = method(:hello)
p m.call(4), m.arity, m.name, [1, 2].map(&method(:hello))
p respond_to?(:hello, true), respond_to?(:hello)
n = :hello
p send(n, 7)
p method(:puts).name
[1, 2].each(&method(:puts))
send(:puts, "x")
begin; public_send(:hello, 1); rescue NoMethodError => e; puts e.message; end
def shout(x) = "top #{x}"
class Proxy < BasicObject
  def method_missing(n, *a) = "mm #{n} #{a.inspect}"
  def respond_to_missing?(*) = true
end
class Ghost
  def method_missing(n, *a) = "ghost #{n}"
  def respond_to_missing?(*) = true
  def own(m) = send(m, "%d", 1)
end
x = Proxy.new
p x.__send__(:format, "a"), x.__send__(:shout, 1), x.shout(2)
g = Ghost.new
p g.send(:format, "%d", 4), g.send(:shout, 3), g.own(:format), g.send(:other), g.shout(1), g.public_send(:shout, 1)
class K
  def go = [send(:hello, 1), method(:hello).call(2), %w[1 0x2].map(&method(:Integer))]
end
p K.new.go, 5.send(:hello, 6), K.send(:hello, 7), K.new.respond_to?(:hello), K.new.respond_to?(:hello, true)
def size = "top size"
p "abc".send(:size), "abc".public_send(:size), send(:size)
