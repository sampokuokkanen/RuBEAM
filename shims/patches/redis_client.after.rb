# A client and its connection are identities: every method that uses one changes
# it (the socket it opened, the replies still to come). As Holders their state
# goes with them from one request to the next, through the connection pool.
require "rubeam/holder"

class RedisClient
  include RuBEAM::Holder

  # (`@nodes = [self]` in initialize is a copy from before the rest was set)
  module Common
    def nodes = [self]
  end

  # (the block of `pipelined { |p| … }` and `multi` adds its commands to it; a
  # Pipeline is one too)
  class Multi
    include RuBEAM::Holder
  end
end
