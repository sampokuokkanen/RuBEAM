# what a call's arguments assign stays assigned: yield, a block's call, every kind of receiver
class Y
  def id(x) = x
  def a; i = 0; yield i += 1; i; end
  def b; i = 0; yield(i = 5); i; end
  def c(&k); i = 0; k.call(i += 1); i; end
  def d; i = 0; id(i += 1); i; end
  def e; i = 0; yield 1, (i += 1); i; end
  def f; i = 0; 2.times { yield i += 1 }; i; end
  def g; i = 0; while i < 3; yield i += 1; break if i == 0; end; i; end
  def h; i = 0; yield [i += 1]; i; end
  def k; i = 0; x = yield(i += 1); [i, x]; end
  def l; @i = 0; yield @i += 1; @i; end
  def m; i = 0; [i += 1, i += 1]; i; end
  def n; i = 0; yield(i += 1) if true; i; end
  def o; i = nil; yield(i ||= 4); i; end
end
y = Y.new
%w[a b c d e f g h k l m n o].each { |m| r = y.send(m) { |x| x }; puts "#{m} #{r.inspect}" }
class P1; def go(x, y = 0) = x; def +(o) = o; def [](i) = i; def ==(o) = o; def v=(x); @v = x; end; def k(a:) = a; end
class P2; def go(x, y = 0) = x; def +(o) = o; def [](i) = i; def ==(o) = o; def v=(x); @v = x; end; def k(a:) = a; end
class P3 < P1; def go(x, y = 0) = x; private def hid(x) = x; end
class Z
  def a(o); i = 0; o.go(i += 1); i; end
  def b(o); i = 0; o.go(1, i += 1); i; end
  def c(o); i = 0; o + (i += 1); i; end
  def d(o); i = 0; o[i += 1]; i; end
  def e(o); i = 0; o == (i += 1); i; end
  def f(o); i = 0; o.v = (i += 1); i; end
  def g(o); i = 0; o.k(a: i += 1); i; end
  def h(o); i = 0; o.send(:go, i += 1); i; end
  def j(o); i = 0; o&.go(i += 1); i; end
  def k(o); i = 0; o.go(i += 1) { 1 }; i; end
  def l(o); i = 0; [1].include?(i += 1); i; end
  def m(o); i = 0; "a".center(i += 9); i; end
  def n(o); i = 0; o.class.new.go(i += 1); i; end
  def q(o); i = 0; s = "x"; s << (i += 1).to_s; i; end
  def r(o); i = 0; h = {}; h[i += 1] = 2; i; end
  def s(o); i = 0; o.go(*[i += 1]); i; end
  def t(o); i = 0; m = o.method(:go); m.(i += 1); i; end
  def w(o); i = 0; [1, 2]&.each { |x| i += x }; i; end
  def x(o); i = 0; r = nil&.go(i += 1); [i, r]; end
  def u(o); i = 0; f = ->(x) { x }; f[i += 1]; f.(i += 1); f.yield(i += 1); i; end
end
z = Z.new
%w[a b c d e f g h j k l m n q r s t u w x].each { |m| puts "#{m} " + [P1.new, P2.new, P3.new].map { |o| z.send(m, o) }.inspect }
class Counter
  def up(to, by: 1)
    i = 0
    yield i += by while i < to
  end
end
Counter.new.up(6, by: 2) { |x| p x }
