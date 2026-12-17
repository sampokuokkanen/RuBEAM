# arguments and blocks are evaluated once, in order, whatever the receiver is
class A
  def go(*a) = [:a, a, block_given? ? yield(1) : nil]
end
class B
  def go(*a) = [:b, a, block_given? ? yield(2) : nil]
end
def noisy(x)
  puts "eval #{x}"
  x
end
[A.new, B.new].each do |r|
  x = 1
  p r.go(x, x = 5, x)
  p x
  p r.go(noisy(1), noisy(2)) { |v| v + x }
end
def many(v)
  v.map { |a| a.map { |b| b.map { |c| [c].map { |d| d * 2 } } } }
end
p many([[[1, 2], [3]], [[4]]])
def stop(v)
  v.each { |a| a.each { |b| b.each { |c| return c if c > 2 } } }
  nil
end
p stop([[[1, 2], [3]], [[4]]])
def brk(v)
  v.map { |a| a.map { |b| break b if b > 2; next 0 if b == 1; b } }
end
p brk([[1, 2], [3, 4]])
class C
  def each_thing = yield(self)
  def total(v)
    sum = 0
    v.each { |a| a.each { |b| b.each { |c| sum += c } } }
    each_thing { |s| s.tap { |t| sum += 1 } }
    sum
  end
end
class D < C
  def each_thing = yield(self, 2)
end
p C.new.total([[[1, 2], [3]], [[4]]]), D.new.total([[[1]]])
s = "ab"
p s.gsub(/b/) { |m| m.upcase.sub(/B/) { |n| n * 2 } }
