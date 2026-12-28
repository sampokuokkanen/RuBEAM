class Pt
  attr_reader :x, :y
  def initialize = @x = 1
  def fill
    { :@x => 5, "@y" => 6 }.each { |k, v| instance_variable_set(k, v) }
    self
  end
  def copy(o)
    o.instance_variables.each { |n| instance_variable_set(n, o.instance_variable_get(n)) }
    self
  end
end
a = Pt.new
p a.instance_variable_set(:@x, 3), a.x
b = a.dup
b.instance_variable_set("@y", 4)
p a.y, b.y, b.instance_variables.sort
p Pt.new.fill.y, Pt.new.copy(b).y, Pt.new.fill.x
p b.remove_instance_variable(:@y), b.y
class Ghostly
  def method_missing(n, *) = n
  def respond_to_missing?(*) = true
end
g = Ghostly.new
g.instance_variable_set(:@q, 1)
p g.instance_variable_get(:@q), g.foo
class Conf
  def self.put(n, v) = instance_variable_set("@#{n}", v)
  def self.a = @a
end
Conf.put(:a, 1)
p Conf.a
Conf.instance_variable_set(:@a, 2)
p Conf.a
