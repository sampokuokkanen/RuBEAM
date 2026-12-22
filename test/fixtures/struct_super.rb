class Opt < Struct.new(:name, :klass, :model)
  def initialize(name, klass, model = nil)
    super
    @mark = [name]
  end
  attr_reader :mark

  def name
    super || "none"
  end

  def model
    super || self.model = klass.to_s
  end

  def to_h = super.merge(mark: @mark)
end
o = Opt.new(nil, 2)
p o.klass, o.name, o.model, o.to_h, o.mark
o.name = "x"
p o.name, o.to_a, Opt.new(1, 2, 3).model

# the block of `Struct.new` calls super too, and may set a member named like a method
class Store
  Key = Struct.new(:sql, :binds, :hash) do
    def initialize(sql, binds)
      super(sql, binds, [sql, binds].hash)
    end
  end
end
a, b, c = Store::Key.new("x", [1]), Store::Key.new("x", [1]), Store::Key.new("x", [2])
p a.sql, a.binds, a == b, a.eql?(b), a == c, a.hash == b.hash
cache = { a => 1 }
p cache[b], cache[c], cache.delete(b), cache
