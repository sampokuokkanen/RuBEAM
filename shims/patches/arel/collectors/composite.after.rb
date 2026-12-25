
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
# The visitors append to one collector, whether or not they use what `<<` returns.
require "rubeam/holder"

module Arel
  module Collectors
    class Composite
      include RuBEAM::Holder
    end
  end
end
