# `xs.map(&:name)` compiled as the block `{ |x| x.name }` (Compiler.sym_block)
class Item
  attr_reader :n
  def initialize(n) = @n = n
  def even? = n.even?
  def bump
    @n += 1
    self
  end
  def with(other = :none) = [n, other]
  def method_missing(name, *) = name == :ghost ? "ghost #{n}" : super
  def respond_to_missing?(name, all = false) = name == :ghost || super
end

xs = [3, 1, 2].map { |n| Item.new(n) }
p xs.map(&:n), xs.select(&:even?).map(&:n), xs.sort_by(&:n).map(&:n), xs.sum(&:n), xs.min_by(&:n).n
p xs.group_by(&:even?).transform_values { |v| v.map(&:n) }, xs.partition(&:even?).map(&:size)
p xs.map(&:ghost), xs.any?(&:even?), xs.all?(&:even?), xs.none?(&:nil?), xs.count(&:even?), xs.find(&:even?).n
p xs.map(&:with)
begin
  xs.map(&:nope)
rescue NoMethodError => e
  puts e.message
end
p [1, "a", :b, nil, 2.5, [1], { a: 1 }].map(&:to_s), [[1, 2], [3]].flat_map(&:reverse), [nil, 1].filter_map(&:itself)
p({ a: 1, b: 2 }.map(&:first), { a: 1 }.map(&:last), { a: 1, b: 2 }.sort_by(&:last), { a: 1 }.any?(&:nil?), { a: 1 }.find(&:first))
p (1..3).map(&:to_s), [[1, 2], [3, 4]].to_h(&:reverse), %w[a B].uniq(&:downcase)
p [3, 1, 2].inject(&:+), %w[b a].each(&:upcase), [1, 2].each_with_index.to_a.each(&:first)

# a method of one of those names may give its block more, or ask about it
class Pairs
  def map = [yield(2, 5), yield([7, 8])]
  def select(&b) = [b.arity, b.call(9, 4)]
end
p Pairs.new.map(&:to_s) rescue p $!.class
p Pairs.new.select(&:gcd)
name = :to_s
p [1].map(&name)
def total(list) = list.sum(&:abs)
p total([-1, 2])
