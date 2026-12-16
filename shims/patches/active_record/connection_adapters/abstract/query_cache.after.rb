
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    module QueryCache
      class Store
        include Corundum::Holder
      end
    end
  end
end
