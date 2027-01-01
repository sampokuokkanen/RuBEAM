# RuBEAM: a hub is one object that a thread's code changes from many places: its state is kept in the process
require "rubeam/holder"

module Sentry
  class Hub
    include RuBEAM::Holder

    class Layer
      include RuBEAM::Holder
    end
  end
end
