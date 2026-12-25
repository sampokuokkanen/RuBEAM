# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): a
# branch's children ask their parent for the records it has loaded by then.
require "rubeam/holder"

module ActiveRecord
  module Associations
    class Preloader
      class Branch
        include RuBEAM::Holder
      end
    end
  end
end
