class L
  include Enumerable
  def each = yield(1)
end
class M
  include Comparable
  def <=>(o) = 0
end
p L.new.respond_to?(:map), L.new.respond_to?(:first), L.new.respond_to?(:each_slice), L.new.respond_to?(:zork), L.new.respond_to?(:upcase)
p M.new.respond_to?(:between?), M.new.respond_to?(:map), M.new.respond_to?(:<)
p L.new.public_send(:map) { |x| x + 1 }
