# A constant read through an object's class, or by its name: what's found is kept until another is defined (MethodCache.constant)
module Limits
  MAX = :limits
end
module Late
end
class Base
  include Limits
  SIZE = 1
  def size = self.class::SIZE
  def max = self.class::MAX
  def note = self.class::NOTE
  def note? = self.class.const_defined?(:NOTE)
end
class Mid < Base
  include Late
end
class Leaf < Mid
  SIZE = 3
end
TOP = :top
def tried
  yield
rescue NameError => e
  "#{e.class}: #{e.message}"
end
3.times { p [Base, Mid, Leaf].map { |k| [k.new.size, k.new.max, k::SIZE, k.const_get(:SIZE), k.const_get("MAX"), k.const_defined?(:SIZE), k.const_defined?(:SIZE, false)] } }
p Leaf.new.note?, tried { Leaf.new.note }, tried { Leaf.const_get(:NOTE) }, Leaf.const_defined?(:NOTE)
# defined after they were looked for, further up first
Base.const_set(:NOTE, "base")
p Leaf.new.note, Leaf.new.note?, Leaf.const_get(:NOTE), Base.new.note
Late.const_set(:NOTE, "late")
p Leaf.new.note, Mid.new.note, Base.new.note, Mid.const_defined?(:NOTE, false)
Leaf.const_set(:NOTE, nil)
p Leaf.new.note, Leaf.new.note?, Mid.new.note
p Thread.new { [Leaf.new.note, Mid.new.note, Mid.new.size] }.value
# the top level's, by a class and not with `false`
p Leaf.const_get(:TOP), Leaf.const_defined?(:TOP), Leaf.const_defined?(:TOP, false), tried { Leaf.const_get(:TOP, false) }
p Object.const_get(:TOP), Object.const_get("Base"), Base.const_get(:String), Object.const_defined?(:Nope), Limits.const_get(:MAX), tried { Limits.const_get(:NONE) }
# paths, and a class inside another
class Outer
  class Inner
    DEEP = 9
  end
end
p Outer.const_get(:Inner), Outer::Inner.const_get(:DEEP), Object.const_get(:Outer)::Inner::DEEP
class Child < Outer; end
p Child::Inner, Child.const_get(:Inner)::DEEP, Child.const_defined?(:Inner)
# a module included later
module More
  EXTRA = :more
end
Mid.include(More)
p Mid.const_defined?(:EXTRA), Leaf::EXTRA, Base.const_defined?(:EXTRA)
# one whose value raises
class Broken
  def self.make = raise(ArgumentError, "no value")
end
p tried { Broken.const_get(:VALUE) }
