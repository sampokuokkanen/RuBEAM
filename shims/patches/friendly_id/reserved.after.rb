# RuBEAM: Configuration#use does it (friendly_id/configuration.rb).
module FriendlyId
  module Reserved
    def self.setup(model_class) = nil
    def self.included(model_class) = nil
  end
end
