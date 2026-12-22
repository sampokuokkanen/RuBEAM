# An ivar passed to a block is stored back only when the block changed it:
# a method that may not change self (`yield @name, 0`) works with a block
# that, by its calls' names, might have changed its parameter
class Pair
  attr_reader :name
  def initialize(name) = (@name = name)
  def each_name = (yield @name, 0; self)
end

def touch(s) = s << "!"

pair = Pair.new(+"a")
seen = []
pair.each_name { |n, i| touch(n) if i > 0; seen << [n, i] }
p seen, pair.name
