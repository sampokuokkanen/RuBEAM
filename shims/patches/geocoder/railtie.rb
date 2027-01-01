# RuBEAM: the models' class methods are Active Record's from the start, where the gem extends it in a hook that calls a
# method that does.
require 'geocoder/models/active_record'

module Geocoder
  if defined? Rails::Railtie
    require 'rails'

    class Railtie < Rails::Railtie
      rake_tasks do
        load "tasks/geocoder.rake"
        load "tasks/maxmind.rake"
      end
    end
  end

  class Railtie
    def self.insert = nil
  end
end

ActiveSupport.on_load(:active_record) do
  extend Geocoder::Model::ActiveRecord
end
