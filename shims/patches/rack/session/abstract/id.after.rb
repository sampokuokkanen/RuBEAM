
# RuBEAM: `env` is a value, so a session the app changes must be an object
# the middleware shares with it (see RuBEAM::Holder): it's put in `env` before
# the app is called, and saved after.
require "rubeam/holder"

module Rack
  module Session
    module Abstract
      class SessionHash
        include RuBEAM::Holder
      end
    end
  end
end
