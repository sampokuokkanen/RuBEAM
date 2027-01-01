# RuBEAM: a transport remembers through its client: its state is kept in the process. What Sentry's server said
# about sending less is for every process (each request is one), so it's in a table they share
require "rubeam/holder"
require "rubeam/shared"

module Sentry
  class Transport
    include RuBEAM::Holder

    alias_method :__initialize, :initialize

    def initialize(configuration)
      __initialize(configuration)
      @rate_limits = RuBEAM::SharedHash.new
    end
  end
end
