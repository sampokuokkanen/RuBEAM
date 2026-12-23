p "a.b.c".partition("."), "a.b.c".rpartition("."), "abc".partition("x"), "abc".rpartition("x"), "a1b2".partition(/\d/), "a1b2".rpartition(/\d/)
p "b".between?("a", "c"), 5.between?(1, 3), :b.clamp(:c, :d)
p [1, 2].intersect?([2, 3]), [1].intersect?([3]), [[1, 2], [3, 4]].transpose, [5, 6].each_index.to_a
p({ a: 1, b: 2 }.each_with_object([]) { |(k, v), acc| acc << k })
p 6.anybits?(2), 6.allbits?(6), 6.nobits?(1), 6.numerator, 6.denominator, 65.ord, 6.real, 1.size
p [1, 2].chain([3]).to_a, { a: 1 }.to_set.size
s = +"abc"; s.prepend("x", "y"); p s
s[0] = "Q"; p s; s[0, 2] = "R"; p s; s["b"] = "BB"; p s; s[/B+/] = "z"; p s; s[0..1] = ""; p s
a = [1, 2, 3, 4]; a[1, 2] = [9]; p a; a[0..1] = [7, 8, 9]; p a; a[5] = 1; p a
p "a.b.a".rindex("a"), "abab".rindex("b", 2), "a1b2".rindex(/\d/), "x".rindex("q"), "abc".rindex("c", -2)
r = (1..5)
p r.begin, r.end, r.public_send(:begin), r.send("end"), r.step(2).to_a, r.public_send(:step, 2).to_a, r.public_send(:cover?, 3), r.send(:exclude_end?)
w = Hash.new(0)
p w.merge(a: 1)[:b], w.dup[:z], w.select { true }[:q], w.each {}[:n]
v = Hash.new { |hh, k| hh[k] = [] }
p v.dup[:x], /b(c)/.match("abcd").offset(1), /b(c)/.match("abcd").offset(0)
t = +"hello"; p t.slice!(/l+/); p t; p t.slice!(1); p t
b = [1, 2, 3, 4]; p b.slice!(1, 2); p b
class Alo; attr_reader :a; def initialize(x) = @a = x; end
class Alo2 < Alo; end
k = Alo2; r = k.allocate; p r.a
r.send(:initialize, 5); p r.a
Alo.instance_variable_set(:@z, 5)
p Alo.instance_variable_get(:@z), Alo2.instance_variable_defined?(:@z)

class Visible
  def a = 1
  private def b = 2
  private
    def c = 3
end
class MoreVisible < Visible
  def d = 4
end
p Visible.instance_methods(false), Visible.private_instance_methods(false).sort
p MoreVisible.private_method_defined?(:b), MoreVisible.private_method_defined?(:a), MoreVisible.private_instance_methods.include?(:c), MoreVisible.instance_methods.include?(:c)
h = { a: 1, n: nil }
p h.delete(:b) { |k| [k] }, h.delete(:a) { 6 }, h.delete(:n) { 7 }, h
a = [1, 2, 1]
p a.delete(3) { :none }, a.delete(1) { :none }, a
p(/a/.options, /a/i.options, /a/m.options, /a/mix.options, Regexp::MULTILINE, Regexp::IGNORECASE, Regexp::EXTENDED)
p (/a/m.options & Regexp::MULTILINE) == Regexp::MULTILINE, Regexp.union("a.b", /c/i), Regexp.new("x", Regexp::IGNORECASE), /a/ == /a/i, /a/i.casefold?
p(/(?<a>.)(?<b>.)/.names, Regexp.union(/a|b/), Regexp.union(["x", "y"]))
p "/u/%{id}" % { id: 4 }, "%<a>05.1f|%-5<b>s|%%|%{c}" % { a: 2.25, b: "x", c: nil }, format("%{a}-%<b>d", a: 1, b: 2)
begin
  "%{zz}" % { a: 1 }
rescue KeyError => e
  p e.message
end
p "%s" % { a: 1 }
p "%.1f %.0f %.0f %.2f %.3f %f %.2f %.1f %.10f" % [2.25, 0.5, 1.5, -0.005, 1234567.25, 1, 1e20, -0.04, 0.1]
