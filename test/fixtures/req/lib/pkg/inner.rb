module Pkg
  SCALE = 10

  module Calc
    extend self

    def scaled(xs)
      d = (0...xs.size).to_a
      xs.size.times { |i| d[i] = xs[i] * SCALE + helper(i) }
      d
    end

    private

    def helper(i) = i
  end

  class Box
    attr_reader :v
    def initialize(v) = (@v = v)
    def doubled = Box.new(Calc.scaled([v]).first * 2)
  end
end
