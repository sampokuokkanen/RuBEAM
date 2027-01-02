# A class with a `send` of its own, made by forward: `x.send(:now)` is that
require "forwardable"
class Inner
  def deliver(x) = [:inner, x]
end
class Post1
  extend Forwardable
  def_delegator :@i, :deliver, :send
  def initialize = @i = Inner.new
  def now = :now
end
p Post1.new.send(:now), Post1.new.__send__(:now)
