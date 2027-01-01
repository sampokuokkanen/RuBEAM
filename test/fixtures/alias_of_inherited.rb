# an alias, in a subclass, of a method the superclass or a module has: changes of arguments, keywords, blocks, arity
module Counting
  def note(log, word = "x", *more, at: 1, **rest, &block)
    log << [word, more, at, rest, block&.call]
    nil
  end
end
class Base
  include Counting
  attr_reader :n, :m
  def add(e) = (e[:x] = 1; nil)
  def grow = @n = (@n || 0) + 1
  def pair(e, k: 1) = (e[:k] = k; @m = k)
  def each_twice = 2.times { |i| yield i }
  def top = (e = {}; named(e); e)
  def named(e) = nil
  def self.build(list, name:) = (list << name; new)
  def value = "base"
end
class Kid < Base
  alias named add
  alias more grow
  alias both pair
  alias_method :noted, :note
  alias twice each_twice
  alias count n
  alias super_value value
  def value = "kid"
  def old = super_value
  class << self
    alias make build
  end
  def run = (e = {}; named(e); more; both(e, k: 3); [e, n, m])
end
class Grandkid < Kid
  alias again both
  alias also named
end
kid = Kid.new
p kid.run, kid.top, kid.count, kid.old, kid.value
log = []
kid.noted(log)
kid.noted(log, "a", 2, 3, at: 4, by: 5) { :block }
p log
kid.twice { |i| print i }
puts
made = []
p Kid.make(made, name: "one").class, made
grand = Grandkid.new
h = {}
grand.again(h, k: 9)
grand.also(h)
p h, grand.m, grand.top
begin
  kid.both
rescue ArgumentError => e
  puts e.class
end
# the alias is the inherited method, also where a subclass overrides that with one that calls the alias
class Above; def x(a) = [a]; def sum(l) = (l << 1; @s = 1); def s = @s; end
class Middle < Above
  alias y x
  alias total sum
end
class Below < Middle
  def x(a) = y(a) + [:below]
  def sum(l, more) = total(l)
end
p Below.new.x(1), Below.new.y(1)
below = Below.new
l = []
below.sum(l, 2)
p l, below.s
