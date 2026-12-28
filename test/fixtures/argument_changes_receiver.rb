# An argument that changes the receiver in place: the receiver is one object, so
# the call sees it as the argument left it. (One that only assigns the variable
# anew doesn't: the call has the old value.)
class Lists
  attr_reader :l, :h, :n, :s
  def initialize
    @l = [1, 2, 3]
    @h = { k: [1, 2, 3], j: 4 }
    @n = 1
    @s = +"abc"
    @o = { in: { k: [1, 2] } }
  end
  def append = (@l << @l.pop; @l)
  def push = (@l.push(@l.shift); @l)
  def unshift = (@l.unshift(@l.pop, @l.pop); @l)
  def in_hash = (@h[:k] << @h[:k].pop; @h)
  def deep = (@o[:in][:k] << @o[:in][:k].shift; @o)
  def concat = (@l.concat(@l.pop(2)); @l)
  def splat = (@l.push(*@l.shift(2)); @l)
  def index = (@l[0] = @l.pop; @l)
  def insert = (@l.insert(1, @l.delete_at(0)); @l)
  def by_method = (@l << take; @l)
  def by_method2 = (@l.push(9, take, 8); @l)
  def plus = (@l += [@l.pop]; @l)
  def plus2 = @l + [@l.pop]
  def member = @l.include?(@l.pop)
  def move = (@h[:m] = @h.delete(:j); @h)
  def memo = (@h[:m] ||= @h.delete(:j); @h)
  def add_to = (@h[:j] += @h[:k].pop; @h)
  def string = (@s << @s.slice!(0); @s)
  def nested = (@l << [@l.pop, [@l.pop]]; @l)
  def in_block = (2.times { @l << @l.shift }; @l)
  def value = @l.push(@l.shift)
  def tern = (@l << (@l.size > 2 ? @l.pop : 0); @l)
  # an integer assigned anew: the old value is added
  def old_value = [@n + bump, @n]
  def old_value2 = [@n * (@n += 1), @n]
  def old_list = [@l + again, @l]
  private
  def take = @l.pop
  def bump = @n += 1
  def again = @l = [7]
end

p Lists.new.append
p Lists.new.push
p Lists.new.unshift
p Lists.new.in_hash
p Lists.new.deep
p Lists.new.concat
p Lists.new.splat
p Lists.new.index
p Lists.new.insert
p Lists.new.by_method
p Lists.new.by_method2
p Lists.new.plus
p Lists.new.plus2
p Lists.new.member
p Lists.new.move
p Lists.new.memo
p Lists.new.add_to
p Lists.new.string
p Lists.new.nested
p Lists.new.in_block
p Lists.new.value
p Lists.new.tern
p Lists.new.old_value
p Lists.new.old_value2
p Lists.new.old_list

x = [1, 2, 3]
x.push(x.shift)
p x
p x + [x.pop]
x += [x.shift]
p x
h = { k: [1, 2, 3], j: 1 }
h[:k] << h[:k].pop
h[:m] = h.delete(:j)
h[:k][0] = h[:k].pop
p h
l = Lists.new
l.l << l.l.pop
l.h[:k] << l.h[:k].shift
p l.l, l.h
i = 1
p i + (i += 1), [0, 0, 0].fill(i, i += 1)
def two(l) = (l.push(l.pop, l.shift); l)
p two([1, 2, 3])
