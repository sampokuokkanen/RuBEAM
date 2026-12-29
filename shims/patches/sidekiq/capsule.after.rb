# RuBEAM: see config.after.rb
require "rubeam/shared"

class Sidekiq::Capsule
  include RuBEAM::Shared
end
