# RuBEAM: `OmniAuth.config.path_prefix = "/x"` changes the one Configuration there is, which every request reads:
# an object that's shared, not a copy.
require "rubeam/shared"

module OmniAuth
  class Configuration
    include RuBEAM::Shared
  end
end
