module Own
  class Hash < ::Hash; end
  class Array; end
  class TypeError; end

  def self.kind(x)
    case x
    in {a: 1, **rest} then [:hash, rest]
    in [a, *, b] then [:array, a, b]
    in Hash then :own
    else :none
    end
  end

  def self.must(x)
    x => {a:}
    a
  end
end

class Point
  def deconstruct = [1, 2, 3]
  def deconstruct_keys(_) = nil
end

p Own.kind({a: 1, b: 2}), Own.kind([1, 2, 3]), Own.kind(Own::Hash.new), Own.kind(4), Own.must({a: 5})
begin
  Own.must({b: 1})
rescue NoMatchingPatternKeyError => e
  puts e.message
end
begin
  Own.kind(Point.new)
rescue ::TypeError => e
  puts e.message
end
