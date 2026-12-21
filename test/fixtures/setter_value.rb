class Root
  attr_reader :path
  def initialize(p) = (@path = p; @root = {})
  def path=(v)
    @path = v
    @root.each { |k, x| x }
  end
end
class A
  def initialize = @p = Root.new(nil)
  def p1(v) = (r = Root.new(nil); a = r.path = v; a)
  def p2(v) = (a = @p.path = v; a)
  def ps = (@ps ||= Root.new(nil))
  def p3(v) = (a = ps.path = v; a)
  def p4(v) = ps.path = v
end
a = A.new
p a.p1(1), a.p2(2), a.p3(3), a.p4(4)
x = Root.new(nil)
p(x.path = 5)
