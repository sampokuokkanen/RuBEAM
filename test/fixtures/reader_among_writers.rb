# `x.items << v` where x's class only reads items, and another class writes them too
class Writer
  attr_accessor :items
  def initialize = @items = []
end

class Reader
  attr_reader :items
  def initialize = @items = []
end

class Memo
  def items = @items ||= {}
end

w = Writer.new
w.items << 1
r = Reader.new
r.items << 1
r.items << 2
r.items.concat([3])
m = Memo.new
m.items[:a] = 1
m.items[:b] = 2
p w.items, r.items, m.items

class Holds
  def initialize = @r = Reader.new
  def add(v) = @r.items << v
  def all = @r.items
end
h = Holds.new
h.add(5)
h.add(6)
p h.all
