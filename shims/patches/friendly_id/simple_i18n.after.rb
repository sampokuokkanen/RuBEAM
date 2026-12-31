# RuBEAM: Configuration#use does it (friendly_id/configuration.rb), and Model's methods are here: the hook that
# includes Model runs too late for a compiled class.
module FriendlyId
  module SimpleI18n
    def self.setup(model_class) = nil
    def self.included(model_class) = nil
    include Model
  end
end
