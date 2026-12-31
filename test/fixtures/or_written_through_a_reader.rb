class Box
  attr_accessor :c
  def initialize = @c = {}
  def a1(k, v) = (c[k] ||= Set.new).add(v)
  def a2(k, v) = (c[k] ||= []) << v
  def a3(k, v) = (@c[k] ||= Set.new).add(v)
  def a4(k, v) = (@c[k] ||= []) << v
  def a5(k, v) = (self.c[k] ||= []) << v
  def a6(k, v) = (c[k] ||= []).push(v)
  def a7(k, v) = (c[k] ||= {})[v] = 1
  def a8(k, v)
    (c[k] ||= +"") << v
    nil
  end
  def a9(k, v)
    (c[k] ||= {}).merge!(v => 2)
    nil
  end
  def b1(k, v) = (c[k] ||= {}).store(v, 2)
  def b2(k, v) = c[k].add(v)
  def b3(k, v) = (c[k] || c[:z]).add(v)
end
%i[a1 a2 a3 a4 a5 a6 a7 a8 a9 b1].each do |m|
  b = Box.new
  b.send(m, :k, "v")
  b.send(m, :k, "w")
  p [m, b.c]
end
b = Box.new
b.c = {k: Set[1]}
b.b2(:k, 2)
p b.c
h = {}
(h[:a] ||= Set.new).add(1)
(h[:a] ||= Set.new).add(2)
p h
class Box2
  attr_accessor :c
  def initialize = @c = {k: Set[1], z: []}
  def b2(k, v) = c[k].add(v)
  def b4(k, v) = self.c[k].add(v)
  def b5(k, v)
    c[k] ||= []
    c[k] << v
  end
  def b6(k, v)
    self.c[k] ||= []
    self.c[k] << v
  end
  def b7(k, v) = c.dig(k).push(v)
end
b = Box2.new
b.b2(:k, 2)
b.b4(:k, 3)
b.b5(:y, 3)
b.b6(:x, 3)
p b.c
