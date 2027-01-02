# A class with a `send` of its own, made by alias_method: `x.send(:now)` is that
require "forwardable"
class Inner
  def deliver(x) = [:inner, x]
end
class Post1
  def deliver(x, *r) = [:deliver, x, r]
  alias_method :send, :deliver
  def now = :now
end
p Post1.new.send(:now), Post1.new.__send__(:now)
