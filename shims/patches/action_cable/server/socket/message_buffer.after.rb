# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
require "rubeam/holder"

module ActionCable
  module Server
    class Socket
      class MessageBuffer
        include RuBEAM::Holder
      end
    end
  end
end
