# RuBEAM: the settings are the client's and everybody's (Sentry.configuration.x = …): the state is kept in the process, and published
require "rubeam/holder"

module Sentry
  class Configuration
    include RuBEAM::Holder
  end
end
