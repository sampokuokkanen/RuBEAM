# `x.send(:name)` is the call it names, of a private method too (RuBEAM.Sent)
class Account
  attr_reader :log
  def initialize(n) = (@n = n; @log = [])
  def twice = send(:secret) * 2
  def other(o) = o.send(:secret)
  def both(o) = [o.send(:secret), (o.secret rescue "private: #{$!.class}")]
  def add!(x) = (send(:note, "add #{x}"); __send__(:bump, x); self)
  def each_twice(&b) = send(:walk, 2, &b)
  def self.make(...) = send(:build, ...)
  def self.build(n, plus: 0) = new(n + plus)
  private_class_method :build
  private
    def secret = @n
    def note(s) = @log << s
    def bump(x) = @n += x
    def walk(n) = n.times { |i| yield i, @n }
    def opts(a, b = 2, *r, k: 0, **o, &blk) = [a, b, r, k, o, blk&.call(a)]
    def empty? = @n == 0
  protected
    def kept = :kept
end
class Sub < Account
  private def secret = super + 100
end
class Ghost
  def method_missing(m, *a, **k) = m == :secret ? [:ghost, a, k] : super
  def respond_to_missing?(m, _ = false) = m == :secret
end
def tried
  yield
rescue NoMethodError, ArgumentError, FrozenError => e
  "#{e.class}: #{e.message}"
end

a = Account.new(5)
p a.send(:secret), a.__send__(:secret), a.twice, a.other(Account.new(7)), a.other(Sub.new(7)), Sub.new(1).twice, a.other(Ghost.new)
p tried { a.secret }, tried { a.kept }, a.send(:kept), tried { a.public_send(:secret) }, a.public_send(:twice), tried { a.send(:nothing) }
# changes stay
a.send(:bump, 10)
p a.send(:secret), a.add!(1).send(:secret), a.log, a.send(:bump, 2), a.twice
[1, 2].each { |x| a.send(:bump, x) }
x = a.send(:bump, 1) if a.send(:secret) > 3
p x, (a.send(:empty?) ? 1 : 2), !a.send(:empty?)
list = [Account.new(1), Account.new(2)]
p list.map { |o| o.send(:secret) }, list.sum { _1.send(:secret) }
# arguments of every kind
p a.send(:opts, 1), a.send(:opts, 1, 3, 4, k: 5, z: 6) { |v| v * 10 }, a.send(:opts, *[1, 2, 3], **{ k: 1 })
a.each_twice { |i, n| p [i, n] }
a.send(:walk, 1) { |i, n| p [i, n] }
p Account.make(1, plus: 2).twice, tried { Account.build(1) }
none = nil
p none&.send(:secret), a&.send(:secret), tried { none.send(:secret) }
# core values, writers, and Kernel's own
s = +"abc"
p s.send(:upcase), s.send(:<<, "d"), s, [3, 1].send(:sort), [1, 2].send(:map) { |v| v + 1 }, 5.send(:+, 3), { a: 1 }.send(:fetch, :a), [1].send(:first)
h = { a: 1 }
h.send(:store, :b, 2)
h.send(:delete, :a)
p h
S = Struct.new(:v)
t = S.new(1)
p t.send(:v=, 4), t.v, t.send(:v), t.send(:[], 0)
send(:puts, "puts")
a.send(:puts, "its puts")
p send(:format, "%03d", 7), a.send(:class), a.send(:is_a?, Account), a.send(:respond_to?, :secret), a.send(:respond_to?, :secret, true)
def helper(x) = [:top, x]
p send(:helper, 1), a.send(:helper, 2)
class Account
  send(:define_method, :later) { @n.to_s }
  send(:alias_method, :again, :later)
  send(:private, :later)
end
p a.again, a.send(:later)
p a.freeze.send(:secret)

class Object
  private
  def everybodys(x = 1) = "#{x} of everybody"
end
p String.send(:everybodys), 5.send(:everybodys, 2), Object.new.send(:everybodys)
