# Only the class that has the method gets what it includes, and only when it includes it
module Tracking; def tracked? = true; end
module Tracks
  def attr_accessor(*names)
    include Tracking
    super
  end
end
class Order
  extend Tracks
  attr_accessor :a
end
class Plain; attr_accessor :x; end
p Order.new.tracked?, Plain.include?(Tracking), Plain.new.respond_to?(:tracked?)

module Plug; def listed? = true; end
module Gem1
  def setup(_)
    include Plug
  end
end
module Later
  def self.extended(base) = base.define_singleton_method(:setup) { |x| @s = x }
end
class Other
  extend Later
  setup 5
end
p Other.instance_variable_get(:@s), Other.include?(Plug)

module Votable; def votes = 1; end
module ActsAs
  def maybe(on: true)
    return self unless on
    include Votable
    self
  end
end
class Post
  extend ActsAs
  maybe on: false
end
p Post.include?(Votable), Post.new.respond_to?(:votes)
