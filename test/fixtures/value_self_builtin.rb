# Builtins of the value self wraps, called without a receiver: a module's or a
# subclass's method of the name, method_missing, and a method defined at run
# time still answer
module Counting
  def size
    "module size #{super}"
  end
end

class Bag < Hash
  include Counting
  def report
    [size, length, default_proc.nil?, key?(:a), fetch(:a, 0)]
  end
end

class Plain < Hash
  def report
    [size, default, key?(:a), to_a]
  end
end

class Late < Hash
  def report = [length, keys]
end

class Missing < Hash
  def method_missing(n, *a) = "mm #{n}"
  def respond_to_missing?(*) = true
  def report = [size, empty?]
end

class Sub < Plain
  def size = 99
end

b = Bag.new
b[:a] = 1
p b.report
pl = Plain.new(5)
pl[:x] = 2
p pl.report
s = Sub.new
s[:q] = 1
p s.report
l = Late.new
l[:z] = 3
Late.define_method(:length) { 42 }
p l.report
m = Missing.new
p m.report
