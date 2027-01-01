# A module with a Hash and an Array of its own: which one a `when` or an is_a? means
module HH
  class Hash < ::Hash; end
  class Array < ::Array; end
  class Mash < Hash
    def conv(val)
      case val
      when self.class then :self
      when Hash then :hh
      when ::Hash then :hash
      when ::Array then Array.new(val.length) { |i| conv(val[i]) }
      else :other
      end
    end
    def is(v) = [v.is_a?(::Hash), v.is_a?(Hash), v.is_a?(self.class), v.is_a?(Mash), Hash === v, ::Hash === v]
    def nw(v) = self.class.new(v)
    def initialize(src = nil, default = nil, &blk)
      up(src) if src
      default ? super(default) : super(&blk)
    end
    def up(*hs)
      hs.each { |h| _up(h) }
      self
    end
    def _up(h, &blk)
      h.each_pair do |k, v|
        v = conv2(v, true)
        v = conv2(yield(k, self[k], v), true) if blk && key?(k)
        cw(k.to_s, v, false)
      end
    end
    private :_up
    def conv2(val, duping = false)
      case val
      when self.class then val.dup
      when Hash then duping ? val.dup : val
      when ::Hash
        val = val.dup if duping
        self.class.new(val)
      else val
      end
    end
    def cw(k, v, c = true) = store(k, c ? conv2(v) : v)
  end
end
m = HH::Mash.new
p m.conv({}), m.conv(HH::Hash.new), m.conv(m), m.conv([1, {}]), m.is({}), m.is(HH::Hash.new), m.nw({a: 1}).class
n = HH::Mash.new({a: {b: 1}, c: 2})
p n, n["a"].class, n.size
module Txt
  class String < ::String; end
  class Integer; end
  def self.kind(x)
    case x
    when String then :own
    when ::String then :core
    when Integer then :never
    when Float, Symbol then :plain
    else x.is_a?(Integer) ? :no : :rest
    end
  end
  def self.saved(x)
    raise x
  rescue ArgumentError => e
    e.class
  end
end
p ["a", Txt::String.new("b"), 1, 1.5, :c].map { |x| Txt.kind(x) }, Txt.saved(ArgumentError)
