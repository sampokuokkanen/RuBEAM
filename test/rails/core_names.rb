# Names ActiveSupport gives one core class (String#first), called on others and
# on objects; and `new` and `name` of a class held in a variable.
require "active_support/all"

class Pile
  def initialize(*xs, **kw, &blk)
    @xs = xs
    @xs << kw if kw.any?
    @xs << blk.call if blk
  end

  # (these change it, so a call of the name may change its receiver)
  def first = @xs.shift
  def last = @xs.pop
  def name = (@name ||= "pile")
  def left = @xs
end

class Named
  def self.new(x) = [:named, x]
  def self.name = "other"
end

class Loose
  def self.method_missing(n, *a) = n == :nothing ? super : [n, a]
  def self.respond_to_missing?(*) = true
end

class Told < Pile; end

[[1, 2, 3], "abc", Pile.new(4, 5, 6), 1..9].each do |v|
  p v.first
  p v.is_a?(Pile) ? v.last : v.last(1)
  p v.left if v.is_a?(Pile)
end
p [1, 2, 3].first(2), "abc".first(2), [].first, "".last, { a: 1 }.first
[:sym, String, Pile, Told, Named, Pile.new].each { |v| p v.name }

[Pile, Told].each do |k|
  o = k.new(1, 2, a: 3) { 4 }
  p o.class, o.left
end
[Array, String, Named, Hash].each { |k| p k.new(*(k == Hash ? [] : k == String ? ["s"] : [2])) }
p Loose.anything(1), [Loose].map { |k| k.whatever }, [Loose].map { |k| k.name }
begin
  [Loose].each { |k| k.nothing }
rescue NoMethodError => e
  puts e.message
end
begin
  [Comparable].each { |k| k.new }
rescue NoMethodError => e
  p e.class
end

s = "a<b".html_safe
p s.class, s.html_safe?, s + "<i>", s == "a<b", "x".html_safe.html_safe.class, "é".html_safe.length
class Sub < String; end
p Sub.new("<z>").html_safe.class, Sub.new("<z>").html_safe, "".html_safe

# a core method replaced at run time
Array.define_method(:second_last) { self[-2] }
p [1, 2, 3].second_last
