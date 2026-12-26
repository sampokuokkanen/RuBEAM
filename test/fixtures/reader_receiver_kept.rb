# The receiver is read through a reader, the method called changes it, and an
# argument changes self too: both changes stay (the mail gem's header)
class Bag < Array
  def add(x) = push(x)
end

class Count
  attr_reader :n
  def initialize = @n = 0
  def up(by) = @n += by
end

class Box
  def items
    @items ||= Bag.new
  end

  def count
    @count ||= Count.new
  end

  def tag = @tag ||= "t"
  def step = @step = (@step || 0) + 1
  def set(v) = items.add([v, tag])
  def push(v) = items.push([v, tag])

  def many
    count.up step
    count.up(step)
    count.up(step + step)
    [count.n, step]
  end
end

b = Box.new
b.set(1)
b.push(2)
b.set(3)
p b.items, b.many, b.count.n
