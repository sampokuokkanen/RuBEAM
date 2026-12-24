# Corundum: shared, changing state behind a handle (see Corundum::Holder). A
# join's node is given its table when the joins are made, and is asked for it
# when the columns are selected.
require "corundum/holder"

module ActiveRecord
  module Associations
    class JoinDependency
      class JoinPart
        include Corundum::Holder
      end
    end
  end
end
