module Loud
  def self.extended(base)
    puts "extended #{base.class}"
  end
  def greet(n) = super(n).upcase + suffix
  def suffix = "!"
  def note(x)
    @notes = (@notes || []) + [x]
    self
  end
  def notes = @notes
end
class Person
  attr_accessor :name
  def initialize(name) = @name = name
  def greet(n) = "#{name} greets #{n}"
  def twice(n) = greet(n) + greet(n)
end
a = Person.new("ann")
b = Person.new("bob")
r = a.extend(Loud)
puts a.greet("x"), b.greet("x"), r.greet("y"), a.twice("z")
a.note(1)
a.note(2)
p a.notes, a.class, a.is_a?(Loud), b.is_a?(Loud), Loud === a, a.is_a?(Person), a.instance_of?(Person), Person.subclasses
p a.respond_to?(:suffix), b.respond_to?(:suffix)
def f(o) = o.greet("f")
puts f(a), f(b), [a, b].map { |o| o.greet("m") }
c = a.clone
puts c.greet("clone"), a.dup.greet("dup")

# state set by the hook, through its base
module Counted
  def self.extended(base)
    base.count = 10
    super
  end
  attr_accessor :count
  def more = (self.count += 1)
end
d = Person.new("dee")
d.extend(Counted)
d.more
p d.more, d.name
d.extend(Loud)
puts d.greet("both"), d.count, d.is_a?(Counted), d.is_a?(Loud)

# several at once: the first one's methods come first
module One; def who = "one #{defined?(super) ? super : "-"}"; end
module Two; def who = "two #{defined?(super) ? super : "-"}"; end
e = Object.new
f2 = Person.new("eve")
f2.extend(One, Two)
puts f2.who
f2.extend(One)
puts f2.who

# where the class isn't known: any with the methods the module needs
module Quiet
  def greet(n) = super.downcase
end
class Robot
  def greet(n) = "BEEP #{n}"
end
class Tall < Person
  def greet(n) = "TALL " + super
end
def hush(x)
  x.extend(Quiet)
  x
end
puts hush(Robot.new).greet("X"), hush(Tall.new("Tom")).greet("X"), Tall.new("Tom").greet("X")

# itself, in its own method; held in an attribute; in an array
class Shy
  attr_accessor :friend
  def initialize(shy)
    extend(Hidden) if shy
  end
  def to_s = "shy"
end
module Hidden
  def to_s = "hidden #{super}"
end
puts Shy.new(true), Shy.new(false)
s = Shy.new(false)
s.friend = Robot.new
s.friend.extend(Quiet)
puts s.friend.greet("ATTR")
p Shy.new(true).class, Shy.new(true).then { |x| x.class == Shy }, Person.subclasses
puts [Shy.new(true), Shy.new(false)].map { |x| case x when Hidden then "h" when Shy then "s" end }.join
begin
  d.nothing
rescue NoMethodError => err
  # (CRuby shows the object's address here)
  puts err.message.include?("Person"), err.message.include?("+")
end
class Team
  def initialize = @lead = Person.new("lea")
  def loud! = @lead.extend(Loud)
  def meet = @lead.greet("team")
end
t = Team.new
puts t.meet
t.loud!
puts t.meet
class Klassy; end
module Tools; def tool = "tool"; end
Klassy.extend(Tools)
puts Klassy.tool

# the hook runs each time
module Noted
  def self.extended(base)
    base.times = (base.times || 0) + 1
  end
  attr_accessor :times
end
n = Robot.new
n.extend(Noted)
n.extend(Noted)
p n.times
