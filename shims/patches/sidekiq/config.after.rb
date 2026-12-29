# RuBEAM: there's one configuration, which initializers, requests and workers all read and change
require "rubeam/shared"

class Sidekiq::Config
  include RuBEAM::Shared
end
