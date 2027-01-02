# A reader with the name of a core method that gives a new value: what it holds is changed, as by any other reader
class Line
  attr_reader :n
  def initialize = @n = 0
  def up = (@n += 1; self)
  def where(**c) = (@n += c.size; self)
end
class Cart
  attr_reader :entries, :keys, :lines, :chars, :bytes
  attr_accessor :values, :split, :format
  def initialize
    @entries, @keys, @lines, @chars, @bytes = [], {}, Line.new, +"", [3, 1]
    @values, @split, @format = Line.new, [], [2, 1]
  end
  def add = entries << 9
  def add_self(x) = self.entries.push(x)
  def sort = @sort ||= []
  def merge(x) = { x => 1 }
  def select = entries.select { |e| e.to_i > 2 }
  def reverse = @entries.reverse
end
class Holder
  attr_reader :cart
  def initialize = @cart = Cart.new
  def put(x) = @cart.entries << x
  def both = cart.entries.concat([7, 8])
end
c = Cart.new
c.entries << 1
c.entries.push(2)
c.entries[0] = 5
c.entries[3] ||= 6
c.keys[:a] = 1
c.keys[:b] ||= []
c.keys[:b] << 2
c.lines.up
c.lines.where(a: 1)
c.values.up
c.values.where(b: 1)
c.chars << "x" << "y"
c.bytes.sort!
c.split << :s
c.format.sort!
c.sort << 4
c.add
c.add_self(10)
p c.entries, c.keys, c.lines.n, c.values.n, c.chars, c.bytes, c.split, c.format, c.sort

puts "== through another object"
h = Holder.new
h.put(1)
h.both
h.cart.entries << 2
h.cart.values.up
h.cart.keys[:z] = 0
p h.cart.entries, h.cart.values.n, h.cart.keys
carts = { a: Cart.new }
carts[:a].entries << 1
carts[:a].lines.up
p carts[:a].entries, carts[:a].lines.n

puts "== what's made new"
hash = { b: 1, a: 2 }
p hash.keys.sort!, hash.keys << :c, hash.values.push(3), hash
p hash.entries.push(1).size, hash.merge(1 => 2).size, hash.sort.reverse!, hash
text = "a\nb"
p text.lines.push("c"), text.chars.shift, text.bytes.pop, text.split.concat([1]), text
list = [3, 1]
p list.reverse << 1, list.entries << 2, list.sort.push(9), list
p c.select.push(0), c.reverse.push(0), c.entries, c.merge(1).store(2, 3)
def last_of(h) = h.values.pop
p last_of(hash), hash
class Bag < Hash
end
bag = Bag.new
bag[:x] = 1
bag.keys << :y
bag.values.clear
p bag

puts "== a Struct's members"
Row = Struct.new(:values, :keys)
row = Row.new([1], { a: 1 })
row.values << 2
row.keys[:b] = 2
p row.values, row.keys, row.to_a, row
Size = Struct.new(:size, :hash, :to_h, :each, keyword_init: true)
size = Size.new(size: 4, hash: [1], to_h: 2, each: "e")
size.hash << 2
size.each << "f"
p size.size, size.hash, size.to_h, size.each, size.members, size.to_a, size == size.dup
class Entry < Struct.new(:entries, :length)
  def length = super + 1
end
entry = Entry.new([1], 2)
entry.entries << 2
p entry.entries, entry.length, entry.size
Point = Data.define(:hash, :inspect) do
  def sum = hash + inspect
end
p Point.new(1, 2).sum, Point.new(hash: 3, inspect: 4).hash, Point.new(1, 2) == Point.new(1, 2)

puts "== a class's own"
class Registry
  class << self
    def entries = @entries ||= []
    def keys = [1, 2]
  end
end
Registry.entries << 1
Registry.entries.push(2)
Registry.keys << 3
p Registry.entries, Registry.keys

puts "== a value just made"
require "pathname"
class Names
  attr_reader :chars, :to_a, :reverse
end
def made(h) = h
p({ b: 1, a: 2 }.select { |_, v| v }.keys.sort!, made(hash).keys.push(2), made({ x: [1] }).fetch(:x).entries << 2)
p (1..3).to_a.push(4), "b a".split(" ").sort!, "a,b".sub(",", "b").chars.uniq!, [1, 2].map { |x| x + 1 }.reverse.push(0), 12.to_s << "x"

puts "== a method that makes its answer"
class Made
  @entries = { x: 3, y: 1 }
  def self.entries = @entries.values
  def self.raw = @entries
  attr_reader :raw
  def initialize = (@raw, @entries, @chars, @lines = { b: 2, a: 1 }, { b: 2, a: 1 }, [2, 1], %w[b a])
  def entries = list
  def list = @entries.values
  def chars = [*@chars]
  def lines = @lines.map { |l| "> #{l}" }
  def keys = @raw.keys
  def kept = [@raw, @entries, @chars, @lines]
end
p Made.entries.sort!, Made.raw
made_one = Made.new
p made_one.entries.sort!, made_one.chars.sort!, made_one.lines.sort!, made_one.keys.sort!, made_one.kept
class Plain
  attr_reader :lines
  def initialize = @lines = %w[b a]
  def raw = @lines
end
class Quoted < Plain
  def lines = super.map { |l| "> " + l }
end
quoted = Quoted.new
p quoted.lines.sort!, quoted.raw, quoted.lines

puts "== in the object's own methods, a reader written in any way"
class Report
  def lines
    @lines = [] unless defined?(@lines)
    @lines
  end

  def chars
    return @chars if @chars
    @chars = []
  end

  def bytes
    load unless @loaded
    @bytes
  end
  def load = (@loaded, @bytes = true, [1, 2, 3])
  def keys = (@keys || (@keys = {}))
  def sort(dir = nil) = @sort ||= []
  def reverse
    if @reverse then @reverse else @reverse = [] end
  end
  def add(x)
    lines << x
    chars.push(x)
    keys[x] = 1
    sort.concat([x])
    reverse << x
    lines[3] = x
    bytes.shift
  end
  def all = [lines, chars, bytes, keys, sort, reverse]
end
report = Report.new
p report.add("a"), report.add("b"), report.all
class Steps
  def self.entries
    @entries = [] unless @entries
    @entries
  end
  def self.add(x) = entries << x
end
Steps.add(1)
Steps.add(2)
p Steps.entries

puts "== what a Struct's own methods use"
class OverValues < Struct.new(:values, :a)
  def values = super || [:none]
end
over = OverValues.new([1], 2)
p over.values, over.to_a, OverValues.new(nil).values
Sup = Struct.new(:a) do
  def values = super + [1]
  def deconstruct = super + [2]
end
p Sup.new(1).values, Sup.new(1).deconstruct
Own2 = Struct.new(:to_h, :inspect, :a)
own = Own2.new({ a: 5 }, "i", 2)
case own
in { a: } then p a
end
p own.to_s, own.inspect, own.to_h
Point2 = Data.define(:to_h, :a)
p Point2.new(1, 2).with(a: 5).a
Vals = Struct.new(:values) do
  def values = super || []
end
p Vals.new([1]).values

puts "== self, a number or a string, in a method of Object"
class Object
  def conv(into = nil) = "o"
  def via(key) = "#{key}=#{conv}"
end
class Hash
  def conv(into = nil)
    into << "x" if into
    "h"
  end
end
class Integer
  def conv(into = nil) = "i#{self}"
end
class String
  def conv(into = nil) = "s"
end
into = +"n"
{}.conv(into)
p 2.via("q"), "a".via("q"), nil.via("q"), {}.via("q"), Made.new.via("q"), 2.conv, into

puts "== names that are only a core method's with arguments"
class Edits
  attr_writer :sub
  def sub
    @sub ||= +"s"
    @sub
  end
  def except
    @except = [] unless @except
    @except
  end
  def gsub(x = nil) = @gsub ||= []
  def tr
    return @tr if @tr
    @tr = Report.new
  end
  def self.slice
    @slice = [] unless @slice
    @slice
  end
end
class MoreEdits < Edits
  def except = super
end
edits = Edits.new
edits.sub << "x"
edits.except << 1
edits.gsub << 2
edits.tr.add("c")
Edits.slice << 3
more = MoreEdits.new
more.except << 4
p edits.sub, edits.except, edits.gsub, edits.tr.all, Edits.slice, more.except
class Options
  def initialize = @all = {}
  def method_missing(name, *args) = name.end_with?("=") ? @all[name.to_s.chomp("=").to_sym] = args[0] : @all[name]
  def respond_to_missing?(*) = true
end
options = Options.new
options.merge = []
options.merge << 1
p options.merge
class Cut < Struct.new(:sub)
  def sub = super || []
end
cut = Cut.new([1])
cut.sub << 2
p cut.sub, "abab".sub("a", "c") << "!", { a: 1 }.merge({ b: 2 }).keys.sort!, { a: 1, b: 2 }.except(:a).keys << 3

class Filling
  attr_reader :entries
  def initialize = @entries = [10]
  def add = (@entries << 5; 6)
end
filling = Filling.new
filling.entries << filling.add
p filling.entries
Hidden = Struct.new(:__struct_values, :a)
p Hidden.new(1, 2) == Hidden.new(1, 3), Hidden.new(1, 2) == Hidden.new(1, 2)
