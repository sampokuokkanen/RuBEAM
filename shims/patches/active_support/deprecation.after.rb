
# RuBEAM: a deprecator is an identity, not a value. A library keeps its own
# (`ActiveRecord.deprecator`, memoized on the module) and the application
# keeps the same one in `Rails.application.deprecators`, whose `behavior =`
# and `silenced =` (config.active_support.deprecation = :silence) must reach
# the library's. Held (see RuBEAM::Holder), every copy shares its state.
require "rubeam/holder"

module ActiveSupport
  class Deprecation
    include RuBEAM::Holder
  end
end
