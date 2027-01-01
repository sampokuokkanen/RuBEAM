module Goo
  module Api
    module V1
      class Msg
        X = 3
        class Rep
          Y = 4
          def self.hi = 1
        end
      end
    end
  end
end
F = Goo::Api::V1
G = Goo::Api
p F::Msg::Rep.hi
p F::Msg::Rep::Y, F::Msg::X, G::V1::Msg::Rep.hi, G::V1::Msg::X
module In
  H = Goo::Api::V1
  def self.a = H::Msg::Rep.new.class
end
p In.a, In::H::Msg::Rep
