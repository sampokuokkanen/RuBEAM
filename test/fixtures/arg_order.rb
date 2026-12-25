# Arguments that change self, the receiver or each other
class R
  attr_accessor :a, :b
  def name = @a ||= "n"
  def via(n) = @b ||= n + "!"
  def see(n) = [n, @a]
  def see2(n, m) = [n, m]
  def kw(n:, m: 1) = @b ||= [n, m]
  def blk(n) = @b ||= yield(n)
  def t1 = via(name)
  def t2 = see(name)
  def t3 = see2(name, @a)
  def t4 = kw(n: name)
  def t5 = kw(m: @b, n: via(name))
  def t6 = blk(name) { |x| x + "b" }
  def t7 = self.b = name
  def t8 = [name, @a]
  def t9 = { x: name, y: @a }
  def t10 = "#{name}#{@a}"
  def t11 = via(name + name)
  def t12 = via(*[name])
  def t13 = send(:via, name)
  def t14 = self.via(name)
  def t15 = name + via(name)
  def t16 = via(@a ||= "w")
  def t17 = @b = via(name)
  def t18 = via(see(name).to_s)
  def t19 = (@l ||= []) << name
  def t20 = [via(name), @a, @b]
end
(1..20).each do |i|
  r = R.new
  v = r.send("t#{i}")
  puts "#{i} #{v.inspect} #{r.a.inspect} #{r.b.inspect}"
end
# from outside, with a local
r = R.new; x = r.via(r.name); p x, r.a, r.b
r = R.new; x = r.see(r.name); p x, r.a
r = R.new; r.b = r.name; p r.a, r.b
a = [1]; a.push(a.push(2).size); p a
a = [1]; a.insert(0, a.pop); p a
a = [3, 1]; p [a.shift, a, a.size]
a = [1, 2]; p a.pop + a.size
a = [1, 2]; a[a.pop - 2] = a.size; p a
a = [1, 2, 3]; a.push(*a.pop(2)); p a
h = { a: 1 }; h.store(:b, h.delete(:a)); p h
h = { a: 1 }; h[:c] = h.delete(:a); p h
s = +"ab"; s << s.slice!(0); p s
s = +"ab"; s.concat(s.slice!(0), "-"); p s
r = R.new; r.a = [1]; r.a.push(r.a.pop + 1); p r.a
x = [1]; y = [x.push(2), x.size]; p y
def f(a, b) = [a, b]
x = [1]; p f(x.shift, x)
class P2 < R
  def via(n) = super(name)
  def see(n) = super
  def see2(n, m) = super(name, @a)
  def y = yield(name, @a)
  def t21 = y { |a, b| [a, b] }
  def t22 = see2(1, 2)
  def t23 = via(1)
  def t24 = kw(n: name, m: @a)
  def t25 = kw(n: @a, **{ m: name })
  def t26 = see2(*[name], @a)
end
(21..26).each { |i| r = P2.new; v = r.send("t#{i}"); puts "#{i} #{v.inspect} #{r.a.inspect} #{r.b.inspect}" }
s = +"ab"; p s + s.slice!(0), s
a = [1, 2]; p a.size + a.pop, a
a = [1, 2]; p a + (a = [3]), a
r = R.new; r.a = [1, 2]; p r.a.size + r.a.pop, r.a
a = [1, 2]; p a.first(a.pop), a
h = { a: 1 }; p h.merge(b: h.delete(:a)), h
