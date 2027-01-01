# The local variables that the value of a class's `@x ||= …` sets are there after it
class A
  def initialize(x = 0) = (@l = Mutex.new; @x = x)
  def x = @x
  def self.i
    @i ||= begin
      y = 5
      new(y)
    end
    y
  end
  def self.j(log)
    @j ||= begin
      log << :made
      new(1)
    end
    log
  end
  def self.k
    @k ||= new(z = 7)
    z
  end
  def self.blk
    @b ||= new(yield)
    @b.x
  end
  def self.cnt(l)
    n = 0
    @c ||= begin
      l.each { |v| n += v }
      new(n)
    end
    [n, @c.x]
  end
end
p A.i, A.i
p A.j([]), A.j([])
p A.k, A.k
p A.blk { 9 }, A.blk { 10 }
p A.cnt([1, 2]), A.cnt([5])
