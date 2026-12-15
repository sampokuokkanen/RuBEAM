# included hooks + extend (class methods from modules), super from an extended method
module Greets
  module ClassMethods
    def hello = "hello from #{name}"
    def make = new
  end

  def self.included(base)
    base.extend(ClassMethods)
  end

  def hi = "hi"
end

module Countable
  def count_me = 42
end

class Base
  def self.parse(x) = "base:#{x}"
end

module Parsing
  module ClassMethods
    def parse(x) = "wrapped(#{super})"
  end
  def self.included(base) = base.extend(ClassMethods)
end

class Person < Base
  include Greets
  include Parsing
  extend Countable
end

p Person.hello, Person.make.hi, Person.count_me, Person.parse(1)

# reopening a class to add to it (an include reaches subclasses defined earlier)
class Node
  def a = 1
end
module Scrub
  def scrub! = "scrubbed #{a}"
end
class Elem < Node; end
class Node
  include Scrub
end
p Elem.new.scrub!, Node.new.is_a?(Scrub)

# chained <<
list = []
r = list << 1 << 2 << 3
str = +"x"
str << "y" << "z"
class Acc
  def initialize
    @v = []
  end
  def go
    @v << :a << :b
    @v
  end
end
p list, r, str, Acc.new.go

# appends in a loop, with a user class that also defines <<
class Bag
  def initialize
    @items = []
  end
  def <<(x)
    @items = @items + [x]
    self
  end
  def items = @items
end

def fill
  out = []
  i = 0
  while i < 3
    i += 1
    out << i
  end
  b = Bag.new
  j = 0
  while j < 3
    j += 1
    b << j
  end
  [out, b.items]
end
p fill

# mutation of a literal is just its result
p({a: 1}.merge!(b: 2), [1].push(2), "a".concat("b"))

# String#byteslice, Integer#chr
s = "héllo"
p s.byteslice(0, 2), s.byteslice(1, 2), s.byteslice(10, 2), s.byteslice(6, 2), s.byteslice(-2, 5), s.byteslice(2), s.byteslice(9)
p s.byteslice(1..3), s.byteslice(1...3), s.byteslice(1...), s.byteslice(-3..-1), s.byteslice(0...-1)
p 233.chr(Encoding::UTF_8), 65.chr

# sentinel objects have identity
STOP = Object.new
GO = Object.new
p STOP == GO, STOP.equal?(GO), STOP == STOP, STOP.inspect.start_with?("#<Object")

# \u escapes in regexps, Float constants, nil conversions
p "a\u0001b" =~ /[\u0000- ]/, "xé" =~ /\u{e9}/, "\\u0041" =~ /\\u0041/
p Float::MAX_10_EXP, Float::EPSILON, Float::MAX, Float::DIG
p nil.to_i, nil.to_f, nil.to_h
