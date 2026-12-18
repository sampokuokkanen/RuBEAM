require "active_support"
require "active_support/core_ext/class/attribute"
class Base
  class_attribute :color, default: :red
  class_attribute :size
  class_attribute :quiet, instance_predicate: false
end
class Mid < Base; end
class Leaf < Mid; end
p [Base.color, Mid.color, Leaf.color, Leaf.size]
Mid.color = :blue
p [Base.color, Mid.color, Leaf.color]
Leaf.color = nil
p [Base.color, Mid.color, Leaf.color, Leaf.color?]
Base.size = 3
p [Base.size, Mid.size, Leaf.size, Leaf.new.size, Leaf.new.size?]
Base.color = :green
p [Base.color, Mid.color, Leaf.color]
o = Mid.new
o.color = :pink
p [o.color, Mid.new.color, Base.respond_to?(:quiet?), Base.new.respond_to?(:quiet?)]
