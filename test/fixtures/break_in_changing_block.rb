class Lz
  def with_index(offset = 0, &blk) = [offset, blk]
end
class W
  def initialize = @n = 0
  attr_reader :n
  def y(v, ts)
    ts.each.with_index do |t, i|
      break t.des(v)
    rescue NoMethodError => error
      hh(error, v) if i == ts.length - 1
    end
  end
  def des(v)
    @n += 1
    y(v, [])
  end
  def hh(e, v)
    @n += 1
    [:h, v]
  end
end
class T; def des(v) = v.nil? ? raise(NoMethodError, "x") : v; end
w = W.new
p w.y(1, [T.new]), w.n
p w.y(nil, [T.new, T.new]).size
p w.n
# a block that changes an outer variable and breaks, given to a call that may
# change its receiver
class Walk
  attr_reader :seen
  def initialize = @seen = 0
  def each
    [1, 2, 3].each { |x| @seen += 1; yield x }
  end
  def upto(n)
    out = []
    each do |x|
      out << x
      break if x == n
    end
    out
  end
end
p Walk.new.upto(2)
