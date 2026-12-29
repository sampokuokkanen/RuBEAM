# which class or module a method comes from, and a module's private methods
module A
  def pub = 1
  def turned = 1
  private
    def hid = 2
end
module B
  private def hid2 = 3
end
class C
  include A
  include B
  attr_reader :rd
  private def mine = 4
end
class D < C
  def pub = super
  def other = 1
end
module A
  def again = 1
  private def late = 2
  private def turned = 2
end
module Both
  def a = 1
  def b = 2
  private :b
end
class E1
  include Both
  alias c a
end
p A.instance_methods(false).sort, A.private_instance_methods(false).sort, B.instance_methods(false), B.private_instance_methods(false)
p Both.instance_methods(false), Both.private_instance_methods(false), C.private_instance_methods(false)
p A.private_method_defined?(:hid), A.method_defined?(:hid), C.private_method_defined?(:hid), A.method_defined?(:again), A.method_defined?(:turned)
[:pub, :hid, :hid2, :mine, :rd, :again, :late].each { |m| p [m, C.instance_method(m).owner, D.instance_method(m).owner] }
p D.new.method(:other).owner, C.new.method(:again).owner
p E1.instance_method(:a).owner, E1.instance_method(:b).owner, E1.instance_method(:c).owner
p [].method(:map).owner, "".method(:upcase).owner
class C
  define_method(:dm) { 1 }
end
p C.instance_method(:dm).owner, D.instance_method(:dm).owner
