
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
# The visitors append to one collector, whether or not they use what `<<` returns.
require "corundum/holder"

module Arel
  module Collectors
    class PlainString
      include Corundum::Holder
    end
  end
end
