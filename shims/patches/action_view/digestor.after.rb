# RuBEAM: the tree's nodes refer to each other, in a circle where a partial renders itself, and get their children
# after they're in it: holders, so that each is one object. (A template's digest is worked out once.)
require "rubeam/holder"

module ActionView
  class Digestor
    class Node
      include RuBEAM::Holder
    end
  end
end
