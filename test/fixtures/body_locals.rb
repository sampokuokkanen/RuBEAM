# Local variables of a class body, and of the file around `Class.new do … end`: who sees them.
class Foo
  n = 5
  X = [1, 2].map { |n| n + 1 }
  Y = [1, 2].map { |a| m = a; m + n }
  F = ->(n) { n * 2 }
  G = ->(n: 7) { n * 2 }
  H = [[1, 2]].map { |(n, o)| [n, o] }
  I = ->(q = n) { q }
  define_method(:a) { |n| n }
  define_method(:b) { [3].each_with_object([]) { |i, n| n << i } }
  define_method(:c) { n }
  define_method(:d) { |x = n, k: n| [x, k, [1].map { |n| n }, [1].map { n }] }
  private define_method(:e) { n + 1 }
  def f = e
  define_singleton_method(:g) { n }
  %w[u v].each { |m| define_method(m) { "#{m}#{n}" } }
end
p Foo::X, Foo::Y, Foo::F.(1), Foo::G.(), Foo::H, Foo::I.()
foo = Foo.new
p foo.a(9), foo.b, foo.c, foo.d, foo.d(1, k: 2), foo.f, Foo.g, foo.u, foo.v

p Foo.constants.sort

# opened again, with a local of the same name
class Foo
  n = 6
  define_method(:again) { n }
end
p foo.c, foo.again

# a `class` inside doesn't see them, `Class.new` does
class Outer
  y = 1
  A = y
  class Inner
    y = 2
    B = y
    C = -> { y }
  end
  D = y
  E = Class.new do
    z = y + 10
    define_method(:v) { [y, z] }
  end
end
p Outer::A, Outer::Inner::B, Outer::Inner::C.call, Outer::D, Outer::E.new.v

z = 5
Err = Class.new(StandardError) { define_method(:message) { "m#{z}" } }
p Err.new.message
Mod = Module.new { define_method(:q) { z } }
class Bar; include Mod; end
p Bar.new.q
In = Class.new do
  k = z + 1
  define_method(:a) { [k, z] }
  define_method(:s) { |z| z }
end
p In.new.a, In.new.s(1), z
[:r, :s].each { |n| Bar.define_method(n) { "#{n}#{z}" } }
p Bar.new.r, Bar.new.s
