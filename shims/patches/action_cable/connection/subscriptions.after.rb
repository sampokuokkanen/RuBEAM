# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): the
# connection's list, which a channel removes itself from.
require "rubeam/holder"

module ActionCable
  module Connection
    class Subscriptions
      include RuBEAM::Holder
    end
  end
end
