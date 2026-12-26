# a module's own singleton method, calling super into the modules it extends
module Greets
  def hi(name = "you") = "hi #{name}"
  def only = :only
end

module Louder
  def hi(name = "you") = super.upcase
end

module One
  extend Greets
  def self.hi(name = "one") = [:one, super]
end

module Two
  extend Greets
  extend Louder
  def self.hi(*) = [:two, super]
end

class Three
  extend Greets
  def self.hi(name) = [:three, super(name * 2)]
end

module Four
  extend Greets
end

p One.hi, One.hi("a"), One.only, Two.hi, Two.hi("b"), Three.hi("c"), Four.hi
