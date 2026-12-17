# loops over an object with its own #each, around and inside loops over arrays:
# the variables they rebind come back either way
class Bag
  def initialize(*xs) = @xs = xs
  def each
    @xs.each { |x| yield x }
    self
  end
  def each_with_index
    i = 0
    @xs.each { |x| yield x, i; i += 1 }
  end
end
def total(v)
  sum = 0
  seen = []
  v.each do |a|
    n = 0
    a.each do |b|
      n += 1
      next if b == 3
      b.times { |i| sum += i; seen << [n, i] }
    end
    sum += n * 100
  end
  [sum, seen]
end
p total([[1, 2], [3]])
p total(Bag.new([1, 2], [3]))
p total(Bag.new(Bag.new(1, 2), Bag.new(3)))
p total([Bag.new(1, 2), [3, 2]])
def first_big(v)
  tries = 0
  v.each { |a| a.each { |b| tries += 1; return [b, tries] if b > 2 } }
  [nil, tries]
end
p first_big(Bag.new(Bag.new(1, 2), [3, 4])), first_big([Bag.new(1)])
def table(v)
  h = {}
  last = nil
  v.each_with_index do |row, i|
    row.each_with_index { |x, j| h[[i, j]] = x; last = x; break if j == 1 }
  end
  [h, last]
end
p table(Bag.new([1, 2, 3], Bag.new(4))), table([Bag.new(1, 2, 3), [4]])
class Acc
  def initialize = @n = 0
  attr_reader :n
  def run(v)
    v.each { |a| a.each { |b| b.times { @n += 1 } } }
    self
  end
end
p Acc.new.run(Bag.new(Bag.new(1, 2), [3])).n
