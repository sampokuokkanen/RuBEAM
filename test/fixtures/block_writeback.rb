# Outer variables written by a block given to a user-defined iterator.
class Row
  def initialize(h) = @h = h

  def each_pair(&block)
    @h.each_pair(&block)
    self
  end

  def each_key
    @h.each { |k, _| yield k }
  end

  def each
    @h.each { |k, v| yield [k, v] }
  end
end

def twice
  yield 1
  yield 2
end

# a write under a trailing condition
def conditional
  a = []
  b = []
  c = nil
  twice { |n| a << n if n > 1 }
  twice { |n| b << n unless n > 1 }
  twice do |n|
    case n
    when 2 then c = :two
    end
  end
  twice { |n| next if n == 1; a << n * 10 if n }
  [a, b, c]
end

# iterator names the compiler loops over directly when the receiver is builtin
def collect(r)
  h = {}
  ks = []
  n = 0
  ret = r.each_pair { |k, v| h[k] = v if v }
  r.each_key { |k| ks << k }
  r.each { |k, v| n += v }
  [h, ks, n, ret.class]
end

class Box
  attr_accessor :v
end

def fill
  b = Box.new
  yield b
  b.v
end

p conditional
p collect(Row.new({ "a" => 1, "b" => 2, "c" => nil.to_i }))
p collect({ "a" => 1, "b" => 2 })
p fill { |b| b.v = 3 if true }

class Conf
  def set(&b) = instance_eval(&b)
  def x = @x
end
c = Conf.new
c.set { @x = 5 if true }
p c.x
