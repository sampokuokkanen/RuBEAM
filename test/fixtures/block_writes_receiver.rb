# A block that changes the variable its call is made on. `fetch`, `each_key`,
# `sum` and `then_add` change their receiver in a class here, so every call of
# those names may.
class Other
  attr_reader :n
  def initialize = @n = 0
  def fetch(k) = (@n += 1; yield k)
  def each_key = (@n += 1; yield 1)
  def sum = (@n += 1; yield 1)
  def then_add
    @n += 1
    yield
    @n += 10
    self
  end
end

class Cache
  attr_reader :h, :o, :count
  def initialize = (@h = {}; @o = Other.new; @count = 0)

  def direct(k) = @h.fetch(k) { @count += 1; @h[k] = "#{k}!" }

  def nested(k)
    @h.fetch(k) do
      [1].each { |x| @h["#{k}1"] = x }
      wrap { |_| @h[k] = @h["#{k}1"] + 1 if k }
    end
  end

  def by_method(k) = @h.fetch(k) { store(k, k.size) }
  def replaced(k) = @h.fetch(k) { @h = { k => :new }; :replaced }
  def left(k) = @h.fetch(k) { @h[k] = 5; break :broke }
  def summed = [1, 2].sum { |x| @h[x] = x; x }
  # the call changes its receiver, the block something else of self
  def both = @o.fetch(1) { |x| @count += x }
  def store(k, v) = @h[k] = v
  def wrap = yield(self)
end

c = Cache.new
2.times { p c.direct(:x) }
2.times { p c.nested("y") }
2.times { p c.by_method("abc") }
p c.count, c.h
p c.left(:l), c.left(:l)
p c.summed, c.h
p c.replaced(:n), c.replaced(:n), c.h
p c.both, c.both, c.count, c.o.n

h = {}
2.times { p h.fetch(:a) { h[:a] = 1 } }
h.fetch(:b) { [2].each { |v| h[:b] = v } }
h.fetch(:c) { h = h.merge(c: 3) }
p h
list = [3, 4]
p list.sum { |x| list += [x]; x }, list
o = Other.new
o.then_add { h[:d] = 4 }
o.fetch(1) { |x| h[:e] = x }
p o.n, h
