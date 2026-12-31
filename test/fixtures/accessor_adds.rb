# Several adds in one expression, to what a method returns
module Settings
  class << self
    attr_accessor :paths, :title
    def list = @list ||= []
    def list=(list)
      @list = list
    end
  end
  self.paths = []
  self.title = +"a"
end

class Box
  attr_accessor :items, :text
  def initialize
    @items = []
    @text = +""
  end

  def fill
    items << 1 << 2
    self.items.push(3).push(4, 5) << 6
    text << "x" << "y"
    self
  end
end

Settings.paths << "a" << "b" << "c"
Settings.paths.push("d").push("e") << "f"
Settings.title << "b" << "c"
p Settings.paths, Settings.title
Settings.list << 1 << 2
p Settings.list
p (Settings.list << 3 << 4).size
p Settings.list
box = Box.new.fill
box.items << 7 << 8
box.items.push(9).push(10, 11)
p box.items, box.text
boxes = { a: [] }
boxes[:a] << 1 << 2
p boxes
p Settings.paths.map(&:upcase).push("x") << "y"
p Settings.paths.size
Thread.new { Settings.paths << "t" << "u" }.join
p Settings.paths.last(2)
boxes[:a].push(3) << 4
grid = [[[], []]]
grid[0][1] << 1 << 2 << 3
words = Hash.new { |h, k| h[k] = [] }
words["x"] << "a" << "b"
p boxes, grid, words["x"], (grid[0][0] << 1 << 2)
def fresh = [1]
p fresh << 2 << 3, fresh

# Not every `<<` returns its receiver: the next is called on what it returned
require "date"
class Stack
  attr_reader :items
  def initialize(items = []) = @items = items
  def push(x) = Stack.new(@items + [x])
end
class Flags
  attr_accessor :bits, :day, :log
  def initialize
    @bits = 1
    @day = Date.new(2020, 5, 31)
    @log = []
  end
  def more(x) = (log << x; x)
end
flags = Flags.new
bytes = [1, 2]
one = 1
fs = { f: ->(x) { x + 1 }, s: Stack.new }
p flags.bits << 1 << 2, flags.bits, bytes[0] << 8 << 8, one << 2 << 3, (flags.day << 1 << 1).to_s, bytes
p (fs[:f] << ->(x) { x * 2 } << ->(x) { x - 3 }).call(10), fs[:s].push(1).push(2).push(3).items

# Each is there when the next one's argument is asked for, also when that raises
flags.log << flags.log.size << flags.log.size
flags.log << :a << flags.more(:b) << :c
begin
  flags.log << 7 << Integer("x")
rescue ArgumentError
end
begin
  boxes[:a] << 7 << Integer("x")
rescue ArgumentError
end
p flags.log, boxes
i = -1
all = [Box.new, Box.new]
all[(i += 1)].items << 1 << 2
p all.map(&:items), i

# A part of an Array or a String is a new one
part = [1, 2, 3, 4]
word = +"hello"
from = 0..1
p part[0..2] << 9 << 8, part[0, 2].push(7).push(8), part[from] << 5, word[0, 2] << "x" << "y", word[0] << "z", part, word
part[1, 2] << 0
word[/l+/] << "m"
p part, word

# Other names that add
local = []
local.push(1).append(2) << 3 << 4
(local << 5).push(6)
local.concat([7]).unshift(0) << 8
p local
box.text.concat("a") << "b" << "c"
p box.text
