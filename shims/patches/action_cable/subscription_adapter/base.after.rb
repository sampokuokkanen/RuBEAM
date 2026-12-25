# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder): the
# server's one adapter, with everyone's subscriptions.
require "rubeam/holder"

module ActionCable
  module SubscriptionAdapter
    class Base
      include RuBEAM::Holder
    end
  end
end
