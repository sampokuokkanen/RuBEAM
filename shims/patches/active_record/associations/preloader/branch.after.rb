# Corundum: shared, changing state behind a handle (see Corundum::Holder): a
# branch's children ask their parent for the records it has loaded by then.
require "corundum/holder"

module ActiveRecord
  module Associations
    class Preloader
      class Branch
        include Corundum::Holder
      end
    end
  end
end
