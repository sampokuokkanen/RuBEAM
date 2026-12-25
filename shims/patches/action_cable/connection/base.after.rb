# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): its
# subscriptions and channels hold the connection, and change it.
require "rubeam/holder"

module ActionCable
  module Connection
    class Base
      include RuBEAM::Holder
    end
  end
end
