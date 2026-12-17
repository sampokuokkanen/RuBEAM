class Base
  def self.scope(name, body)
    m = proc { |*args, **kw| [self.name, body.call(*args)] }
    singleton_class.define_method(name, &m)
    name
  end
  def self.scope2(name, body)
    singleton_class.define_method(name) { body.call }
  end
end
class Post < Base
  scope :popular, -> { :pop }
  scope :over, ->(n) { n }
  scope2 :two, -> { 2 }
end
class Sub < Post; end
p Post.popular, Post.over(3), Post.two, Sub.popular, Post.respond_to?(:popular), Base.respond_to?(:popular)
module Err
  class Lost < StandardError; end
end
p Post.const_get("Err::Lost"), Object.const_get("Err::Lost")
