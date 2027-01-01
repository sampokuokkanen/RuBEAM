# RuBEAM: what a slot renders is kept in it, and it's in its component's list of them: one object.
require "rubeam/holder"

module ViewComponent
  class Slot
    include RuBEAM::Holder
  end
end
