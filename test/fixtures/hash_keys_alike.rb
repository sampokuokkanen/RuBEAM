# Keys that are alike: 0.0 and -0.0, 1 and 1.0, in Arrays and Ranges too, in small and large Hashes; by identity they aren't
p({ [0.0] => :found }[[-0.0]], { (0.0..1.0) => :r }[-0.0..1.0], { [[0.0], 1] => :n }[[[-0.0], 1]], { [0.0] => 1 }.key?([-0.0]), { [0.0] => 1 }.merge([-0.0] => 2), [0.0].eql?([-0.0]))
b = (1..30).to_h { |i| [i, i] }.merge([0.0] => :found, (0.0..1.0) => :r)
p b[[-0.0]], b[-0.0..1.0], b.key?([-0.0]), b.fetch([-0.0], :no), b.values_at([-0.0]), b.dup.delete([-0.0]), b.merge([-0.0] => 2).size, b[[0]], b[[0.0]]
h = { [0.0] => 1 }; h[[-0.0]] = 2; p h; b[[-0.0]] = 3; p b.size
i = { 0.0 => :value }.compare_by_identity
p i.values_at(-0.0), i[-0.0], i.key?(-0.0), i.fetch(-0.0, :no), i.values_at(0.0), i.dig(-0.0), i.slice(-0.0)
i[-0.0] = 1; p i.size
b = {}.compare_by_identity; 30.times { |i| b[i] = i }; b[0.0] = :v; p b.values_at(-0.0), b[-0.0], b.key?(-0.0)
class Other
  def [](key)
    @key = key
  end
  def fetch(k, d = nil) = @key = k
  def key?(k) = @key = k
end
def read(h) = h[-0.0]
def fe(h) = h.fetch(-0.0, :no)
def ke(h) = h.key?(-0.0)
def fb(h) = h.fetch(-0.0) { :blk }
pairs = [[0.0, :found]] + (1..24).map { |i| [i, i] }
h = pairs.to_h
p read(h), fe(h), ke(h), fb(h), read({ 0.0 => 1 }), fe({ 0.0 => 1 }), ke({ 0.0 => 1 })
k = -0.0; p h[k], h.fetch(k, :no), h.key?(k), h.include?(k)

class K
  attr_reader :n
  def initialize(n) = @n = n
  def eql?(o) = o.is_a?(K)
  def ==(o) = eql?(o)
  def hash = 7
end
a, b = K.new(1), K.new(2)
h = { [1, a] => :integer, [1.0, a] => :float }
p h[[1.0, b]], h[[1, b]], h.size
h[[1.0, b]] = :new; p h.values
p h.delete([1.0, b]), h.values
g = (0..30).to_h { |i| [i, i] }.merge([1, a] => :integer, [1.0, a] => :float)
p g[[1.0, b]], g[[1, b]], g.size; g[[1.0, b]] = :new; p g.values.last(2); p g.delete([1.0, b]), g.values.last(2)
