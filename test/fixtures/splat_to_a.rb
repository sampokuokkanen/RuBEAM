# `*x` of an object calls its to_a; one without it is itself
require "set"
class Pair
  def initialize(a, b) = (@a = a; @b = b)
  def to_a = [@a, @b]
end
class Lone
  def to_s = "lone"
end
class Lazy
  def to_a = @list ||= [7, 8]
end
Point = Struct.new(:x, :y)

def all(*xs) = xs
def three(a, b, c) = "#{a}-#{b}-#{c}"

s = Set.new(["a", "b"])
p [*s], all(*s, "c"), three(*s, "z"), { "a" => 1, "c" => 2 }.except(*s)
p [*Pair.new(1, 2), 3], all(0, *Pair.new(1, 2))
p [*Point.new(3, 4)]
p all(*Lone.new).map(&:to_s)
lazy = Lazy.new
p [*lazy], [*lazy, *lazy].size
p [*nil], [*1], [*1..3], [*{ a: 1 }], [*"s"]
a, *b = *s, "q"
p a, b
case "b"
when *s then puts "in the set"
end
case "x"
when *s then puts "no"
else puts "not in it"
end
