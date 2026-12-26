# a class with a private new makes its own objects, also in constants
class Pol
  private_class_method :new
  attr_accessor :comment
  attr_writer :size
  def self.make(a) = new(a)
  def initialize(a)
    @a = a
  end
  def a = @a
  def more = self.class.__send__(:new, @a + 1)
  def more2 = self.class.send(:new, @a + 2)
end
p Pol.make(1).a, Pol.make(1).more.a, Pol.make(1).more2.a, Pol.send(:new, 9).a, Pol.__send__(:new, 8).a
begin
  Pol.new(1)
rescue NoMethodError => e
  puts e.message
end
begin
  Pol.public_send(:new, 1)
rescue NoMethodError => e
  puts e.message
end
class Pol
  DEF = new(5)
  LIST = [1, 2].map { |x| new(x) }
end
module Sg
  class In
    private_class_method :new
    def self.d = DEFAULT
    def initialize(a) = (@a = a; freeze)
    def a = @a
    DEFAULT = new(7)
  end
end
p Pol::DEF.a, Pol::LIST.size, Sg::In.d.a
# (another class's `new` changes its object)
class Maker
  def initialize = @n = 0
  def new(x) = @n += x
end
m = Maker.new
m.new(3)
p m.new(4)
