
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class StatementPool
      include Corundum::Holder
    end
  end
end
