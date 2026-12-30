# RuBEAM: every middleware changes the one env of its request, and its response keeps it:
# a holder, so that they do here too.
require "rubeam/holder"

module Faraday
  class Env
    include RuBEAM::Holder
  end
end
