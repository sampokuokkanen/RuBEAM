# @@x of a superclass and of a module
class Shape
  @@count = 0
  @@names = []
  def self.count = @@count
  def self.names = @@names
end
class Square < Shape
  def initialize(name)
    @@count += 1
    @@names << name
  end
  def total = @@count
  def self.reset(n) = @@count = n
end
class Tile < Square
  def seen = [@@count, @@names]
end
Square.new("a")
tile = Tile.new("b")
p Shape.count, Shape.names, tile.total, tile.seen
Square.reset(7)
p Shape.count, tile.seen

module Settings
  @@level = 1
  def level = @@level
  def level=(n)
    @@level = n
  end
end
class Uses
  include Settings
  def twice = @@level * 2
  def up = @@level += 1
end
u = Uses.new
u.up
p u.level, u.twice
u.level = 5
p u.twice

# each has its own when neither inherits the other's
class One; @@v = 1; def self.v = @@v; end
class Two; @@v = 2; def self.v = @@v; end
p One.v, Two.v
module Outer
  class Base; @@w = [0]; def self.w = @@w; end
  class Sub < Base; def self.add(x) = @@w.push(x); end
end
Outer::Sub.add(1)
p Outer::Base.w
