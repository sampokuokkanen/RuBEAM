
# Corundum: `env` is a value, so a session the app changes must be an object
# the middleware shares with it (see Corundum::Holder): it's put in `env` before
# the app is called, and saved after.
require "corundum/holder"

module Rack
  module Session
    module Abstract
      class SessionHash
        include Corundum::Holder
      end
    end
  end
end
