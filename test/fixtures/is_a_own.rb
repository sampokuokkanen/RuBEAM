# a class with an is_a? of its own: asked; every other class's tests are unaffected
class Span
  def initialize(v) = @v = v
  def is_a?(k) = k == Span || @v.is_a?(k)
  alias_method :kind_of?, :is_a?
end
class LongSpan < Span; end
class Plain; end

def ask(x) = [x.is_a?(Integer), x.kind_of?(Integer), x.is_a?(String), x.is_a?(Span), x.is_a?(Plain), x.is_a?(LongSpan)]
[Span.new(1), Span.new("s"), LongSpan.new(2), Plain.new, 3, "x", nil].each { |x| p ask(x) }
p((case Span.new(1) when Integer then :int when Span then :span end))
