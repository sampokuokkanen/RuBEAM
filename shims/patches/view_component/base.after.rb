# RuBEAM: a component is changed while it renders, by the block it was given (`card.with_header { … }`) and by its
# template (`content`): one object for all of them, as a view is.
require "rubeam/holder"

module ViewComponent
  class Base
    include RuBEAM::Holder
  end
end
