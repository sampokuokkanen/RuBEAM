# an element of an element, by an index worked out in place, in loops
class Grid
  attr_reader :rows

  def initialize(n)
    @n = n
    @rows = Array.new(n) { Array.new(n) }
  end

  def probe(row, col)
    (-1..1).each do |r|
      next unless (row + r).between?(0, @n - 1)
      (-1..1).each do |c|
        next unless (col + c).between?(0, @n - 1)
        inner = (0..1).cover?(r)
        @rows[row + r][col + c] = inner || c == 0
      end
    end
  end

  def count(i) = 2.times { |k| @rows[i * 2 - k][0] = k }
end
g = Grid.new(4)
g.probe(0, 0)
g.probe(3, 2)
g.count(1)
g.rows.each { |r| p r }

# into a constant's inner hashes
class Builder
  CACHE = { path: {}, url: {} }.freeze
  LISTS = { a: [] }

  def self.build(action, type) = "#{action}-#{type}"
  def self.url = CACHE[:url][nil]

  [nil, "new"].each do |action|
    CACHE[:url][action] = build action, "url"
    CACHE[:path][action] = build action, "path"
  end
  LISTS[:a] << 1
end
Builder::LISTS[:a] << 2
p Builder.url, Builder::CACHE, Builder::LISTS

# `**` of an object with to_hash
class Params
  def initialize(h) = @h = h
  def to_hash = @h
end
def kw(a: 0, **rest) = [a, rest]
p({ **Params.new({ a: 1, "b" => 2 }), c: 3 }, kw(**Params.new({ a: 5, z: 1 })))
begin
  kw(**5)
rescue TypeError => e
  puts e.message
end
