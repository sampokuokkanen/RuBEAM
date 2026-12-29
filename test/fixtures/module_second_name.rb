# a module included by another name for it
module Outer
  module Real
    def hi = "hi #{self.class}"
  end
  Alias = Real
end
class U
  include Outer::Alias
end
p U.new.hi, U.include?(Outer::Real), U.ancestors.first(2)
module Outer
  module Deep
    Again = Alias
    class V
      include Again
      extend Alias
    end
  end
end
Top = Outer::Deep::Again
class W
  include Top
end
p Outer::Deep::V.new.hi, Outer::Deep::V.hi, W.new.hi, W.include?(Outer::Real), W.new.is_a?(Outer::Alias), W.ancestors.first(2)
