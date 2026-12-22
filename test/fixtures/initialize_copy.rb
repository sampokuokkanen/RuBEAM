# dup and clone run the class's own copying methods on the copy
class Box
  attr_accessor :items, :log
  def initialize = (@items = [1]; @log = [])
  def initialize_copy(other)
    super
    @log = other.log + [:copy]
  end
end
a = Box.new
b = a.dup
c = a.clone
b.items += [2]
p a.log, b.log, c.log, a.items, b.items
class Named < Box
  def initialize_dup(other)
    @name = "dup of #{other.items}"
    super
  end
  def initialize_clone(other, freeze: nil)
    @name = "clone"
    super
  end
  attr_reader :name
end
n = Named.new
p n.dup.name, n.dup.log, n.clone.name, n.clone.log, n.name
module Marked
  def initialize_dup(other)
    super
    @marked = true
  end
  def marked? = @marked == true
end
class Doc
  include Marked
  def copy = dup
  def initialize_copy(_) = @from = :copy
  attr_reader :from
end
d = Doc.new
p d.dup.marked?, d.clone.marked?, d.marked?, d.copy.marked?, d.copy.from, d.clone.from
x = [d, 1, "s", nil].map(&:dup)
p x[0].marked?, x[1..]
class Plain
  attr_accessor :v
end
q = Plain.new
q.v = 1
r = q.dup
r.v = 2
p q.v, r.v
class Bag < Hash
  attr_reader :copied
  def initialize_copy(other)
    super
    @copied = other.size
  end
end
g = Bag.new
g[:a] = 1
i = g.dup
i[:b] = 2
p g, i, i.copied, g.copied
