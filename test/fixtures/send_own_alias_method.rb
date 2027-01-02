# A class with a `send` of its own, made by alias_method: `x.send(:now)` is that
require "forwardable"
class Inner
  def __deliver(x) = [:inner, x]
end
class Post1
  def __deliver(x, *r) = [:__deliver, x, r]
  alias_method :send, :__deliver
  def now = :now
end
p Post1.new.send(:now), Post1.new.__send__(:now)
