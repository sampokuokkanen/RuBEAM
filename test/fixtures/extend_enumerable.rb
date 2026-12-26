# `extend Enumerable`: a class or module whose own `each` gives its elements
class Colors
  extend Enumerable
  def self.each
    yield "red"
    yield "blue"
  end
end
p Colors.map(&:upcase), Colors.to_a, Colors.include?("red"), Colors.first, Colors.sort, Colors.count, Colors.respond_to?(:map), Colors.is_a?(Enumerable)
p Colors.each_with_index.to_a, Colors.min, Colors.select { |c| c.size == 3 }
module Sizes
  extend Enumerable
  def self.each(&b) = [3, 1, 2].each(&b)
end
p Sizes.sort, Sizes.sum, Sizes.reduce(:+), Sizes.map { |x| x * 2 }
begin
  Colors.no_such
rescue NoMethodError => e
  puts e.message
end
p Integer.respond_to?(:map), Comparable.respond_to?(:map)
