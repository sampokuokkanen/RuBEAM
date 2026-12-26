# RuBEAM: an application's paths are one object that Rails reaches in many ways
# (`app.paths.add "config/cable"` in Action Cable's engine is read back as
# `app.config.paths["config/cable"]`), and each Path holds its Root, which holds
# its Paths. So both are holders (see RuBEAM::Holder): every copy shares one
# state. As values, a change would stay in the copy it was made to, and each
# Path would have a copy of the Root as it was, with older copies inside: 8 GB
# for a new app's 40 paths.
require "rubeam/holder"

module Rails
  module Paths
    class Path
      include RuBEAM::Holder
    end

    class Root
      include RuBEAM::Holder
    end
  end
end
