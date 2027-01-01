# A class body's locals, conditions and constants: what's set, and when it's there
module Ready
  def self.read
    raise "not ready" unless @ready
    1
  end
  KNOWN = 1
  p constants.include?(:KNOWN)
  @ready = true
  LATER = read
  p LATER
end
p Ready.constants.sort

class A
  if false
    def f(x) = x
  end
  if ENV["HOME"]
    def f = 2
  end
end
p A.new.f
class Parted
  def x(a) = a
  if false
    def x(a, b) = [a, b]
  end
  if ENV["HOME"]
    def x(a) = a + 1
  end
end
p Parted.new.x(1)

class Set
  def c = C
  x = 0
  if ENV["HOME"]
    x = 1
    C = 2
    puts new.c
  end
  p x
end
class B
  def c = C
  def self.seen = [C, D]
  x = 0
  [1].each do |i|
    x += i
  end
  if x == 1
    x = 5
    C = [x]
    D = C + [6]
    puts new.c.inspect, seen.inspect
  else
    C = 0
  end
  p x, C, D
end
y = 1
if y == 1
  y = 2
  TOP = y
end
def top = TOP
p top, y, B::C, B.constants.sort
class C
  x = 0
  begin
    VALUE = (x = 1; raise "bad")
  rescue RuntimeError
    puts "rescued"
  end
  p x
end
p defined?(C::VALUE), C.constants
class C
  if ENV["NOPE"]
    V = 1
  end
  begin
    W = Integer("x")
  rescue ArgumentError
  end
end
p defined?(C::V), defined?(C::W), C.const_defined?(:W)
# a constant named as one of Ruby's
class Older
  RUBY_VERSION = "0"
  if RUBY_VERSION == "0"
    puts "yes"
  else
    puts "no"
  end
end
class Versions
  if "3" == Gem::Version.new("3")
    puts "eq"
  else
    puts "ne"
  end
  if "3" == "3" then puts "eq" end
  if Gem::Version.new("3") == Gem::Version.new("3") then puts "eq" end
  if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3") then puts "ge" end
end
# changed in place after it was set, by the statement or by what it calls; and set again in a retry
class Grown
  x = 0
  if ENV["HOME"]
    x = 1
    LIST = [1]
    LIST << 2
    LIST.push(3)
  end
  p LIST, x
end
p Grown::LIST
class B
  x = nil
  if ENV["HOME"]
    H = {}
    x = %w(a b)
    x.each { |k| H[k] = k.upcase }
  end
  p H
  def self.h = H
end
p B.h, B::H.size
y = 0
if ENV["HOME"]
  y = 2
  TAB = {}
  TAB[:a] = y
end
p TAB
class Reg
  def self.add(k) = TABLE[k] = 1
  n = 0
  if ENV["HOME"]
    TABLE = {}
    add(:x)
    p TABLE
    n = TABLE.size
  end
  p n, TABLE
end
class Retried
  attempts = 0
  begin
    attempts += 1
    NAME = "n#{attempts}"
    raise "a" if attempts < 2
  rescue
    retry
  end
  p NAME, attempts
end
# a local that a block has read, in a branch that isn't taken
class NotTaken
  x = 1
  define_method(:v) { x }
  if ENV["RUBEAM_NOPE"]
    x = 2
  end
  p x, new.v
end
