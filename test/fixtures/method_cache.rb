# methods appearing, changing and going away after a call has been looked up
class A
  def self.add(n, v) = define_method(n) { v }
  def self.drop(n) = remove_method(n)
end
class B < A; end
def try(o, n)
  o.respond_to?(n) ? o.public_send(n) : :none
end
b = B.new
p try(b, :x), try(b, :x)
A.add(:x, 1)
p try(b, :x), try(b, :x)
A.add(:x, 2)
p try(b, :x)
B.add(:x, 3)
p try(b, :x), try(A.new, :x)
B.drop(:x)
p try(b, :x)
A.drop(:x)
p try(b, :x), try(A.new, :x)
p B.respond_to?(:made)
A.define_singleton_method(:made) { :made }
p B.respond_to?(:made), B.public_send(:made)
p b.is_a?(A), b.is_a?(A), b.is_a?(String)
