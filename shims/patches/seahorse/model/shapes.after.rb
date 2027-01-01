# RuBEAM: an API's shapes are constants that refer to each other in any order, and to themselves
# (`Expression.member = ShapeRef.new(shape: Expression)`): objects with an identity, not copies.
require "rubeam/shared"

module Seahorse
  module Model
    module Shapes
      class Shape
        include RuBEAM::Shared
      end

      class ShapeRef
        include RuBEAM::Shared
      end
    end
  end
end
