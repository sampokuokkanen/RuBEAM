# Objects are values. Instance variables are set in initialize, then frozen.
# "Changing" an object means making a modified copy.

class Point
  attr_reader :x, :y

  def initialize(x, y)
    @x = x
    @y = y
  end

  def +(other) = with(x: x + other.x, y: y + other.y)
  def <=>(other) = (x**2 + y**2) <=> (other.x**2 + other.y**2)
  def to_s = "(#{x}, #{y})"

  def self.origin = new(0, 0)

  # A mutating method (like Swift's `mutating func`): the caller's variable is
  # rebound to the updated copy.
  def move!(dx)
    @x += dx
  end
end

a = Point.new(1, 2)
b = a + Point.new(10, 10)
puts a                       # => (1, 2)
puts b                       # => (11, 12)
p a == Point.new(1, 2)       # => true: structural equality
p a < b                      # => true: comparisons derived from <=>
p [b, a, Point.origin].min   # => #<Point x=0, y=0>
p({ a => "first" }[Point.new(1, 2)])  # value objects work as hash keys

c = a
c.move!(5)
puts c                       # => (6, 2)
puts a                       # => (1, 2): no aliasing, `a` is a different value

# Data-style: attrs without initialize give you a constructor for free.
class Money
  attr_reader :amount, :currency
  def to_s = format("%.2f %s", amount, currency)
end

price = Money.new(amount: 9.5, currency: "EUR")
puts price
puts price.with(amount: 12)

# attr_accessor gives copy-on-write setters: the *variable* is rebound.
class Cart
  attr_accessor :items
end

cart = Cart.new(items: [])
saved = cart
cart.items = ["book"]
p cart.items                 # => ["book"]
p saved.items                # => []

# Inheritance & super still work
class Shape
  attr_reader :name
  def initialize(name) = (@name = name)
  def describe = "#{name} with area #{area.round(2)}"
end

class Circle < Shape
  attr_reader :r
  def initialize(r)
    super("circle")
    @r = r
  end
  def area = Math::PI * r**2
end

puts Circle.new(2).describe

# Classes are closed: no monkey patching.
begin
  class Point
    def evil = :patched
  end
rescue ImmutableError => e
  puts "ImmutableError: #{e.message}"
end
