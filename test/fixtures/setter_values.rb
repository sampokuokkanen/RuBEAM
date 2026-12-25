class Box
  attr_reader :v
  def initialize = (@v = 0)
  def v=(x)
    @v = x
    :other
  end
  def inside = (self.v = 5)
  def cond = nil || self.v = 6
  def last
    self.v = 7
  end
end
module Conf
  class << self
    def config=(x)
      @config = x
      x.to_s if x
      :other
    end
    def config = @config || self.config = 3
    def two = (current = nil || self.config = 4)
  end
end
b = Box.new
p((b.v = 1), b.inside, b.cond, b.last)
x = b.v = 8
p x, b.v
p Conf.config, Conf.two, (Conf.config = 9)
c = Conf
y = c.config = 10
p y
z = nil || c.config = 11
p z
