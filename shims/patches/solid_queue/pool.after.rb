# RuBEAM: the thread that polls and those that run jobs count the free ones together.
require "rubeam/shared"

module SolidQueue
  class Pool
    include RuBEAM::Shared
  end
end
