class Res
  attr_reader :rows
  def initialize = @rows = [[1, 2], [3, 4]]
  def map_rows(m)
    indexes = m.dup
    out = @rows.map { |row| yield row.dup, indexes }
    [out, indexes]
  end
end
class Builder
  def build(row, ix)
    ix[:n] = ix.size
    row + [ix.size]
  end
end
p Res.new.map_rows({ a: 1 }) { |r, ix| Builder.new.build(r, ix) }

module T
  def self.one
    h = {}
    yield h
    h
  end
  def self.two
    h = {}
    yield [], h
    h
  end
end
b = Builder.new
n = 0
p T.two { |a, i| b.build(a, i) }
p T.two { |a, i| n += 1; i[:n] = n }, n
p T.one { |i| i[:a] = 1; next if n == 1; i[:b] = 2 }
p T.one { |i| n += 1; i[:a] = 1; next 5 if n == 2; i[:b] = 2 }, n
p T.one { |i| [1, 2].each { |x| i[x] = n } }
