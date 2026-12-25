# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): a
# connection adds tags to the logger that its socket and channels have.
require "rubeam/holder"

module ActionCable
  module Server
    class TaggedLoggerProxy
      include RuBEAM::Holder
    end
  end
end
