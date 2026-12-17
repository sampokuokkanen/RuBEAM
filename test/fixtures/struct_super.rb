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
