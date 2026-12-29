# RuBEAM: a supervisor, a worker and a dispatcher are each used by several threads:
# the one that polls, the one of the heartbeat, the pool's and whoever says `stop`.
require "rubeam/shared"

module SolidQueue
  module Processes
    class Base
      include RuBEAM::Shared
    end
  end
end
