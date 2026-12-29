# RuBEAM: a request's query counts are one object, which the registry adds to and the
# controller reads and resets through a reference of its own. As values, each changed a
# copy: every request was logged as "ActiveRecord: 0.0ms (0 queries, 0 cached)".
require "rubeam/holder"

module ActiveRecord
  module RuntimeRegistry
    class Stats
      include RuBEAM::Holder
    end
  end
end
