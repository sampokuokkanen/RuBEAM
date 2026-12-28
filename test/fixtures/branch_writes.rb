# a change made in one branch, to each kind of receiver
class Pt
  attr_accessor :n
  def initialize(n) = (@n = n)
end

class Box
  attr_accessor :list, :n, :pt, :grid, :table
  def initialize
    @list = [1, 2]
    @grid = [[1], [2]]
    @table = { a: { b: 1 } }
    @n = 1
    @pt = Pt.new(1)
    @maybe = 3
  end

  def index_op(on)
    if on
      @list[0] += 1
    end
    nil
  end

  def index_op_call(on)
    if on
      @list[0] |= bits
    end
    nil
  end

  def modifier(on) = (@list[1] += 10 if on)
  def bits = 64

  def nested(on)
    unless !on
      @grid[1][0] += 5
    end
    @table[:a][:b] -= 7 if on
    nil
  end

  def index_or(on)
    if on
      @table[:c] ||= 9
      @table[:a][:d] ||= 8
    end
    nil
  end

  def index_and(on)
    if on
      @table[:c] &&= 10
    end
    nil
  end

  def attribute(on)
    if on
      @pt.n += 4
    end
    self.n += 2 if on
    nil
  end

  def attribute_or(on)
    if on
      self.n &&= 40
    end
    nil
  end

  def ivar_and(on)
    if on
      @maybe &&= 5
    end
    nil
  end

  def in_case(x)
    case x
    when 1 then @list[0] += 100
    when 2 then @list[1] += 200
    end
    nil
  end

  def in_and(on)
    on && (@list[0] += 1000)
    nil
  end

  def in_while
    i = 0
    while i < 3
      @list[0] += 1 if i.odd?
      i += 1
    end
    nil
  end

  def in_block(xs)
    xs.each { |x| @list[1] -= x if x > 1 }
    nil
  end

  def in_rescue
    begin
      @list[0] += 1
      raise "x" if @list[0] > 0
    rescue
      @list[1] += 1
    end
    nil
  end

  def show = p(@list, @grid, @table, @n, @pt.n, @maybe)
end

b = Box.new
[false, true].each do |on|
  c = b
  c.index_op(on)
  c.index_op_call(on)
  c.modifier(on)
  c.nested(on)
  c.index_or(on)
  c.index_and(on)
  c.attribute(on)
  c.attribute_or(on)
  c.ivar_and(on)
  c.show
end

b = Box.new
b.in_case(1)
b.in_case(2)
b.in_and(true)
b.in_while
b.in_block([1, 2, 3])
b.in_rescue
b.show

def locals(on)
  xs = [1, [2, 3]]
  pt = Pt.new(1)
  h = { a: [1] }
  if on
    xs[0] += 1
    xs[1][0] += 1
    pt.n += 1
    h[:a][0] += 1
    h[:b] ||= 2
  end
  p xs, pt.n, h
end
locals(false)
locals(true)
