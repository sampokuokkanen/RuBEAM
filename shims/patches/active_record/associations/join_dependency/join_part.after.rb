# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder). A
# join's node is given its table when the joins are made, and is asked for it
# when the columns are selected.
require "rubeam/holder"

module ActiveRecord
  module Associations
    class JoinDependency
      class JoinPart
        include RuBEAM::Holder
      end
    end
  end
end
