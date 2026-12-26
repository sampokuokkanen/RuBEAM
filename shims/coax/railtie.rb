module Coax
  class Railtie < ::Rails::Railtie
    config.coax = Coax.configuration
  end
end
