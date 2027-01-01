require "random/formatter"
p Random.uuid.match?(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/)
p Random.rand(5).between?(0, 4), Random.rand.between?(0, 1), Random.new.rand(1..3).between?(1, 3)
p Random.bytes(4).bytesize, Random.new.bytes(3).bytesize, Random.rand(1.5).class

# a constant set by name in a class's body
module Tables
  module_eval {
    squares = Array.new(4)
    4.times { |i| squares[i] = i * i }
    const_set(:SQUARES, squares).freeze
  }
  const_set :NAME, "tables"
  def self.square(n) = SQUARES[n]
end
p Tables.square(3), Tables::NAME, Tables::SQUARES

# public_method
class Tool
  def cut = "cut"
  private def hidden = 1
end
p Tool.new.public_method(:cut).owner, Tool.new.public_method("cut").call
begin
  Tool.new.public_method(:hidden)
rescue NameError => e
  puts e.class
end

# arguments are evaluated in order: `**h` has what a later one takes out of h
def kw(**k) = p(k)
h = { a: 1, b: 2 }
kw(**h, c: h.delete(:a))
def link(name, **attributes) = kw(**attributes, data: { x: 1 }.merge(attributes.delete(:data) || {}))
link "a", data: { n: 2 }, style: "s"

# a block's value, when it ends in an assignment
class Box
  attr_reader :v
  def v=(x)
    @v = x * 2
    :other
  end
end
p [Box.new].map { |b| b.v = 3 }
[-1, 0, nil].each do |limit|
  p Random.rand(limit)
rescue ArgumentError => e
  puts e.message
end
p Random.rand(1), Random.rand.between?(0, 1), Random.rand(1.5).between?(0, 1.5), Random.rand(2..2)
