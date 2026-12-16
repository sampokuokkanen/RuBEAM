# `super` from method_missing names the method that was missing
class Ghost
  def method_missing(name, *args)
    name.to_s.start_with?("get_") ? [name, args] : super
  end

  def respond_to_missing?(name, all = false) = name.to_s.start_with?("get_") || super
end

p Ghost.new.get_x(1)
begin
  Ghost.new.other(2)
rescue NoMethodError => e
  puts e.message
end
p Ghost.new.respond_to?(:get_a), Ghost.new.respond_to?(:other)

class Tagged
  attr_reader :tag
  def self.new(*) = super.tagged
  def initialize(n) = @n = n
  def tagged
    @tag = "t#{@n}"
    self
  end
end
p Tagged.new(3).tag

class Finder
  def self.key = 1
end
class Plain < Finder; end
class Own < Finder
  def self.key = 2
end
p Plain.method(:key).owner, Own.method(:key).owner
p Plain.is_a?(Plain.method(:key).owner), Finder.is_a?(Own.method(:key).owner), !Finder.is_a?(Plain.method(:key).owner)

class Pairs
  def each_pair
    return enum_for(:each_pair) unless block_given?
    yield :a, 1
    yield :b, 2
  end
end
p Pairs.new.each_pair.to_a, { a: 1, b: 4 }.each_value.max
