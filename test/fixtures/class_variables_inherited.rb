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

# what only a method of the superclass sets isn't shared by classes whose own bodies set one
class Counts; def self.reset! = @@count = 0; def self.kept = @@kept ||= []; end
class Hits < Counts; @@count = 0; @@kept = [:h]; def self.hit = @@count += 1; def self.all = [@@count, @@kept]; end
class Misses < Counts; @@count = 0; @@kept = [:m]; def self.hit = @@count += 1; def self.all = [@@count, @@kept]; end
Hits.hit; Hits.hit; Misses.hit
p Hits.all, Misses.all
class Lazy; def self.start = @@at = 1; def self.at = @@at; end
class Later < Lazy; def self.move = @@at += 1; end
Lazy.start; Later.move
p Lazy.at

class Table; @@__rows = [1]; def self.rows = @@__rows; end
class Wide < Table; def self.add = @@__rows << 2; end
Wide.add
p Table.rows

# in code made when the program runs
class Plan; @@size = 1; def self.size = @@size; end
class Big < Plan; end
name = ["si", "ze"].join
Big.class_eval("def size = @@#{name}\ndef grow = @@#{name} += 1")
Plan.class_eval("def self.twice = @@#{name} * 2")
big = Big.new
big.grow
p big.size, Plan.size, Plan.twice

# set only by methods made from text, compiled in either order
class EvalBase; end
class EvalChild < EvalBase
  def self.compiled = @@value
end
EvalChild.class_eval("def self.value; @@value; end\ndef self.put(n); @@value = n; end")
EvalBase.class_eval("def self.store(n); @@value = n; end\ndef self.value; @@value; end")
EvalBase.store(7)
p EvalChild.value, EvalChild.compiled
EvalChild.put(8)
p EvalBase.value, EvalChild.value

class Object; @@everywhere = 1; end
class Plain; def self.everywhere = @@everywhere; end
p Plain.everywhere
