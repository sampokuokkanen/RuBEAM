# each of these ran for ever, or until memory ran out
class Odd
  def to_s = self
  def inspect = self
end
puts "#{Odd.new}"[0, 5], [Odd.new].inspect[0, 6]
(1..).step(3) { |x| break if x > 9; p x }
p (10..1).step(-3).to_a, (1..10).step(4).to_a, (1...9).step(4).to_a

def error
  yield
rescue => e
  p e.class, e.message
end
error { (1..2).step(0) { } }
error { Array.new(-1) }
error { Array.new(2**62) }
big = (0..100).to_a
error { big.product(*([big] * 10)) }
