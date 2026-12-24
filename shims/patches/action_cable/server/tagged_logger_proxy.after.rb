# Corundum: shared, changing state behind a handle (see Corundum::Holder): a
# connection adds tags to the logger that its socket and channels have.
require "corundum/holder"

module ActionCable
  module Server
    class TaggedLoggerProxy
      include Corundum::Holder
    end
  end
end
