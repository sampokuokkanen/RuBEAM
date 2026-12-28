# Calls by names that some class's method changes itself or its argument by:
# each must reach the receiver's own method, and hand back what it changed.
class Changer
  attr_reader :n
  def initialize = @n = 0
  def put(l, x = 1) = (l << x; @n += 1; l.size)
  def note(l) = (l << :noted; nil)
  def opts(l, a = 2, *rest, k: 3) = (l << [a, rest, k]; @n += 1; l.last)
end

class Reader
  def put(l, x = 5) = [:reader, l.size, x]
  def note(l) = [:reader, l.size]
  def opts(l, a = 7, *rest, k: 8) = [a, rest, k]
end

class Child < Changer
  def put(l, x = 10) = super(l, x * 2) + 100
end

class Grandchild < Child
  def note(l) = (l << :grand; super)
end

module Loud
  def put(l, x = 3) = (l << :loud; super)
end

class Prepended < Changer
  prepend Loud
end

class Missing
  def method_missing(name, *args) = [name, args]
  def respond_to_missing?(*) = true
end

class Inner < Changer
  def run(l) = (a = put(l); note(l); b = put(l, 9); c = opts(l, k: 1); [a, b, c, @n, l])
end

class InnerChild < Inner
  def put(l, x = 0) = (l << [:child, x]; @n += 10; -1)
end

[Changer, Reader, Child, Grandchild, Prepended, Missing].each do |c|
  o = c.new
  l = [0]
  p c, o.put(l), o.put(l, 4), o.note(l), l
  p o.n if o.is_a?(Changer)
end

[Changer, Reader].each do |c|
  o = c.new
  l = []
  p o.opts(l), o.opts(l, 1), o.opts(l, 1, 2, k: 4), l
end

p Inner.new.run([]), InnerChild.new.run([])

# arguments are evaluated once, in order, before the call
o = Changer.new
i = 0
l = []
p o.put(l, (i += 1)), o.put(l, (i += 1)), i, l, o.n

# the wrong number of arguments
begin
  o.note
rescue ArgumentError => e
  puts e.message[/given.*?\)/]
end
begin
  Reader.new.put
rescue ArgumentError => e
  puts e.message[/given.*?\)/]
end

# a method given to a class at run time
class Late; end
Late.define_method(:put) { |l, x = 0| [:late, l, x] }
p Late.new.put([1]), Late.new.put([1], 2)

# nil has none
begin
  nil.put([])
rescue NoMethodError => e
  puts e.message
end

# a method of a reopened core class calling another on self, which is then the
# bare value, or an object of a subclass (with and without its own method)
class Hash
  def note(l) = (l << size; [:hash, l.size])
  def noted(l) = (a = note(l); [a, l])
end

class Array
  def note(l) = (l << first; [:array, l.size])
  def noted(l) = (a = note(l); [a, l])
end

class Options < Hash; end

class OwnOptions < Hash
  def note(l) = (l << :own; [:own, l.size])
end

p({}.noted([]), { a: 1 }.noted([0]), [7].noted([]))
p Options.new.noted([]), OwnOptions.new.noted([])
