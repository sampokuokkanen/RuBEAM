class F
  attr_reader :source
  def initialize(source) = @source = source
  def wrap(s = nil)
    case s
    when String then 1
    else 2
    end
  end
  def update
    yield source = self.source.dup
    self.class.new(source)
  end
  def replace
    update do |source|
      source << "x"
    end
  end
end
p F.new("a").replace.source
