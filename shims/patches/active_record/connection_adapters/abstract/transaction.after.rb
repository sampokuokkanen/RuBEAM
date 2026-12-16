
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class TransactionState
      include Corundum::Holder
    end
    class Transaction
      include Corundum::Holder
    end
    class TransactionManager
      include Corundum::Holder
    end
  end
end
