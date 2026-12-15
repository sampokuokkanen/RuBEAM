class String
  def squish = strip.gsub(/\s+/, " ")
  def squish!
    replace(squish)
  end
  def first(limit = 1) = self[0, limit] || ""
  def blank? = strip.empty?
end
class NilClass
  def blank? = true
  def presence = nil
end
class Object
  def blank? = respond_to?(:empty?) ? !!empty? : !self
  def present? = !blank?
  def presence
    self if present?
  end
  def in?(xs) = xs.include?(self)
end
class Array
  def second = self[1]
  def sum(init = 0) = inject(init) { |a, b| a + b } + 100
end
class Hash
  def symbolize_keys = transform_keys { |k| k.to_sym rescue k }
  def except!(*ks)
    ks.each { |k| delete(k) }
    self
  end
end
class Integer
  def kilobytes = self * 1024
end
s = "  a   b  "
p s.squish, "hello".first(3), "hello".first
s.squish!
p s
p "".blank?, " x ".present?, nil.blank?, nil.present?, "x".presence, "".presence, 2.in?([1, 2])
p [1, 2].second, [1, 2, 3].sum, 4.kilobytes
h = { "a" => 1, "b" => 2 }
h.except!("a")
p h, { "x" => 1 }.symbolize_keys
p "x".respond_to?(:squish), 1.respond_to?(:squish), nil.respond_to?(:presence)
p "  y ".send(:squish), %w[a b].map(&:squish)
def typed(xs) = xs.second
p typed([5, 6])

module Enumerable
  def index_by = to_h { |x| [yield(x), x] }
  def many? = count > 1
end
module Comparable
  def between_ex?(a, b) = self > a && self < b
end
class Bag
  include Enumerable
  def initialize(*xs) = (@xs = xs)
  def each(&b) = @xs.each(&b)
end
p [1, 2, 3].index_by { |x| x * 10 }, [1].many?, (1..3).many?, Bag.new(1, 2).many?, 5.between_ex?(1, 9), "b".between_ex?("a", "c")

module Fmt
  def to_fs(format = :default)
    format == :db ? "BETWEEN #{self.begin} AND #{self.end}" : to_s
  end
  alias_method :to_formatted_s, :to_fs
end
Range.prepend(Fmt)
class Greeter
  def hi(n) = "hi #{n}"
end
module Loud
  def hi(n) = super.upcase + "!"
end
Greeter.prepend(Loud)
class Q2
  prepend Loud
  def hi(n) = "q #{n}"
end
p (1..3).to_fs(:db), (1..3).to_fs, (1..2).to_formatted_s(:db), Greeter.new.hi("a"), Q2.new.hi("b")

class D
  def initialize(o) = (@o = o)
  def method_missing(m, *a, &b) = @o.__send__(m, *a, &b)
  def respond_to_missing?(m, p = false) = @o.respond_to?(m, p)
end
d = D.new("abc")
p d.upcase, d.size, d.respond_to?(:upcase)
