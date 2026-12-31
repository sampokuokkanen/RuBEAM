# Constants whose objects refer to each other in any order, and to themselves: shared objects
# (the AWS gems' shapes)
begin
  require "rubeam/shared"
rescue LoadError
end
unless defined?(RuBEAM::Shared)
  module RuBEAM
    module Shared; end
  end
end
class Shape
  include RuBEAM::Shared
  attr_accessor :name, :value, :member
  def initialize(name) = @name = name
end
class Ref
  include RuBEAM::Shared
  attr_reader :shape
  def initialize(shape) = @shape = shape
end
class Kind < Shape; end
module Api
  Condition = Shape.new("Condition")
  Block = Shape.new("Block")
  Values = Shape.new("Values")
  Tree = Shape.new("Tree")
  Text = Kind.new("Text")
  Condition.value = Ref.new(Values)
  Block.value = Ref.new(Condition)
  Tree.member = Ref.new(Tree)
  Values.member = Ref.new(Text)
end
p Api::Condition.value.shape.name, Api::Block.value.shape.value.shape.member&.shape&.name, Api::Values.member.shape.name
p Api::Tree.member.shape.member.shape.name
Thread.new { p Api::Block.value.shape.value.shape.member.shape.name }.join
