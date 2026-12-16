
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class QueryIntent
      include Corundum::Holder
      attr_writer :arel
    end
  end
end
