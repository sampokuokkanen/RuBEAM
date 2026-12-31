# ::Struct and ::Data, where a module around has one of its own
module Geo
  module Struct; end
  POINT = ::Struct.new(:x, :y) do
    def sum = x + y
  end
  Pair = ::Data.define(:a, :b)
  class Box < ::Struct.new(:w, keyword_init: true); end
  class Tag < ::Data.define(:name)
    def loud = name.upcase
  end
end
p Geo::POINT.new(1, 2).sum, Geo::POINT.new(1, 2), Geo::Pair.new(a: 1, b: 2), Geo::Box.new(w: 3).w, Geo::Tag.new("x").loud
Local = ::Struct.new(:q)
p Local.new(5)
p Geo::POINT.new(1, 2) == Geo::POINT.new(1, 2), Geo::Box < ::Struct, Geo::Tag < ::Data
