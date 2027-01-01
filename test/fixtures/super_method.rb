# the methods above an unbound one, and what they take
module Sized
  def initialize(size: 1, **rest) = super(**rest)
  def label(short) = short
end

class Base
  def initialize(name:, **) = @name = name
  def label = "base"
end

class Middle < Base
  include Sized
  def initialize(**opts) = super
end

class Leaf < Middle
  attr_reader :kind
  def initialize(kind:, **more)
    super(**more)
    @kind = kind
  end
  def label(a, b = 1) = "leaf"
end

def chain(method)
  all = []
  while method
    all << [method.owner, method.parameters]
    method = method.super_method
  end
  all
end

p chain(Leaf.instance_method(:initialize)), chain(Leaf.instance_method(:label)), chain(Middle.instance_method(:label))
p Leaf.instance_method(:kind).super_method, Leaf.instance_method(:label).super_method.arity
p Leaf.new(kind: 1, name: "x", size: 3).kind

# the method that was taken, though the object's class has its own
p Base.instance_method(:label).bind_call(Leaf.new(kind: 1, name: "x")), Leaf.instance_method(:label).bind_call(Leaf.new(kind: 1, name: "x"), 5)
class Base
  define_method(:twice) { |x = 2, &b| b ? b.call(x) : [x, @name] }
end
class Leaf
  def twice = "leaf's"
end
leaf = Leaf.new(kind: 1, name: "n")
p Base.instance_method(:twice).bind_call(leaf), Base.instance_method(:twice).bind_call(leaf, 4) { |v| v * 2 }, leaf.twice
begin
  Leaf.instance_method(:label).bind_call(Object.new, 1)
rescue TypeError => e
  puts e.message
end

# an accessor's, and BasicObject's initialize
class Kept
  attr_accessor :x
  def initialize = nil
end
class Checked < Kept
  def x=(v)
    super
  end
  def x = super
end
class Under < Kept; end
p Checked.instance_method(:x=).super_method.owner, Checked.instance_method(:x).super_method.owner, Under.instance_method(:x=).owner
first = Kept.instance_method(:initialize).super_method
p first.owner, first.arity, first.parameters
