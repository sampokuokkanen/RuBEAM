# What Ruby 4.1 added or changed in the language and the core classes.

# a comma after the last parameter
def foo(a, b,) = [a, b]
p foo(1, 2)
def bar(
  a,
  k: 1,
)
  [a, k]
end
p bar(1, k: 2)

# &nil: no block
def noblk(&nil) = 1
p noblk
begin; noblk { 2 }; rescue ArgumentError => e; p e.message; end
def kw(a, k: 1, &nil) = [a, k]
p kw(1, k: 2)
begin; kw(1, &:x); rescue ArgumentError => e; p e.message; end
l = ->(x, &nil) { x }
p l.(3)

# AbstractMethodError
p AbstractMethodError.superclass
class Shape; def m = raise(AbstractMethodError, "x"); end
begin; Shape.new.m; rescue AbstractMethodError => e; p e; end

# Integer#bit_count
p 0.bit_count, 255.bit_count, (2**100 - 1).bit_count
begin; -1.bit_count; rescue => e; p e.class, e.message; end

# MatchData#integer_at
m = "a12b0x1f".match(/a(?<n>\d+)b(\w+)?/)
p m.integer_at(1), m.integer_at(:n)
m = "12-ff".match(/(\d+)-(\w+)(z)?/)
p m.integer_at(1), m.integer_at(2, 16), m.integer_at(3)

# Range#clamp
p (1..10).clamp(3, 5), (1..10).clamp(5..20), (1..4).clamp(2..), (1...10).clamp(0, 20)

# index with an offset
a = [1, 2, 3, 1, 2]
p a.index(1, offset: 1), a.find_index(2, offset: 2), a.rindex(1, offset: 2), a.index(offset: 3) { |x| x == 2 }

# Lazy#tap_each
x = (1..3).lazy.tap_each { |v| print v }.map { |v| v * 2 }.to_a
puts; p x

# a Struct by index
S = Struct.new(:a); s = S.new(1)
begin; s[5]; rescue => e; p e.class, e.message; end
s[-1] = 4; p s, s[-1]
begin; s[-3]; rescue => e; p e.class, e.message; end
begin; s[:zz] = 1; rescue => e; p e.class, e.message; end
begin; s[7] = 1; rescue => e; p e.class, e.message; end

# Module#descendants
class D1; end; class D2 < D1; end; class D3 < D2; end
p D1.descendants.sort_by(&:name), D3.descendants, D1.subclasses

# ENV.fetch_values
ENV["A_"] = "1"; p ENV.fetch_values("A_"); p ENV.fetch_values("A_", "NOPE") { |k| k * 2 }
begin; ENV.fetch_values("NOPE"); rescue KeyError => e; p e.message; end

# Dir.mkdir with its parents
require "tmpdir"
Dir.mktmpdir { |d| Dir.mkdir(File.join(d, "a/b"), parents: true); p Dir.exist?(File.join(d, "a/b")) }

# a "]" that comes first in a set
[["[]a]", "]"], ["[]a]", "a"], ["[]a]", "b"], ["[^]a]", "]"], ["[^]a]", "b"], ["[]", "]"], ["[]]", "]"], ["[a]", "a"], ["[]-a]", "^"], ["[]]x", "]x"], ["[", "["]].each { |g, s| p [g, s, File.fnmatch(g, s)] }

# why a comparison failed
[-> { 1 < "a" }, -> { 1 < nil }, -> { 1.5 > :a }, -> { "a" < 1 }, -> { [1, nil].sort }, -> { [2, 1].sort { nil } }, -> { "a" * nil }, -> { [1][nil] }].each do |f|
  f.call
rescue => e
  puts "#{e.class}: #{e.message}"
end

class Priv; def x = 1; private def y = 2; end
p Priv.method_defined?(:x), Priv.method_defined?(:y, true, true)
