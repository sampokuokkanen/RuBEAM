# an attr_reader that a subclass overrides with a method
class Base
  def initialize(x) = @items = x
  def count = items.size
  def count_self = self.items.size
  def add(x)
    items << x
    self
  end
  def safe = items&.size
  def each_one(&b) = items.each(&b)
  def list = items.map { |i| i * 2 }
  def same?(other) = items == other.items
  protected
    attr_reader :items
end
class Lazy < Base
  def initialize(n)
    super(nil)
    @n = n
  end
  protected
    def items = (1..@n).to_a
end
a = Base.new([1])
b = Lazy.new(3)
p a.count, b.count, a.count_self, b.count_self, a.safe, b.safe
p a.list, b.list, b.same?(Base.new([1, 2, 3]))
a.add(5)
p a.count
b.add(5)
p b.count
