# `X.send :include, M`, as written when include was private
class Code
  def initialize(n) = @n = n
end
module Exp
  module A; def as_a = "a#{@n}"; end
  module B; def as_b = "b#{@n}"; end
end
Code.send :include, Exp::A
Code.include Exp::B
Code.__send__(:include, Comparable)
p Code.new(1).as_a, Code.new(2).as_b, Code.include?(Exp::A), Code < Comparable
