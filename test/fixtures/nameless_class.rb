# a class with no name made to try a module on
module Helps
  def tags = %w[a b]
end
module Deep
  module More
    def more = tags.size
  end
  class Tries
    def go = Class.new.include(Helps, More).new.more
  end
end
class Named
  def tags = ["named"]
  def x = 1
end
d = Class.new.include(Helps).new
p d.tags, d.is_a?(Helps), d.class.name, d.class.to_s.start_with?("#<Class:0x")
p Deep::Tries.new.go, Class.new(Named).include(Deep::More).new.x

# a nameless subclass, to make an instance of or kept with ||=
class Renderer
  def self.renderer = "a renderer of #{superclass}"
  attr_reader :x
  def initialize(x = 0) = @x = x
end
module Rendering
  def self.renderer = @renderer ||= Class.new(Renderer).renderer
end
p Rendering.renderer, Rendering.renderer, Class.new(Renderer).new(3).x, Class.new(Renderer).new.is_a?(Renderer)
p Class.new(StandardError).new("a message").message

class Base
  class << self
    attr_accessor :setting
    def kind = "a #{superclass} of #{setting.inspect}"
    def look = @setting || superclass.look
  end
  self.setting = 5
  def asks = [self.class.kind, self.class.look]
end
module Keeps
  def self.it = @it ||= Class.new(Base).new
end
it = Keeps.it
p it.asks, it.class.superclass, it.class.name, it.class.to_s.start_with?("#<Class:0x"), it.class.new.asks
p [it.class].map { |c| c.look }, it.class.respond_to?(:kind), it.class < Base, it.equal?(Keeps.it)
