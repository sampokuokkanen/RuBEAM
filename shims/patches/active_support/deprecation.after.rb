
# RuBEAM: a deprecator is an identity, not a value. A library keeps its own
# (`ActiveRecord.deprecator`, memoized on the module) and the application
# keeps the same one in `Rails.application.deprecators`, whose `behavior =`
# and `silenced =` (config.active_support.deprecation = :silence) must reach
# the library's. Shared: a library may make its own in a request
# (`@deprecator ||= …`), and every later one uses it.
require "rubeam/shared"

module ActiveSupport
  class Deprecation
    include RuBEAM::Shared
  end
end
