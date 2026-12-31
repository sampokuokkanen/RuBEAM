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
