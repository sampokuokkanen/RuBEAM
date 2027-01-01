# RuBEAM: with Ahoy.quiet the gem redefines Rails::Rack::Logger#call in an initializer.
# Methods are compiled with the program, so it's a module here, prepended when the file
# loads, that asks for the setting itself.
module Ahoy
  class Engine < ::Rails::Engine
    initializer "ahoy", after: "sprockets.environment" do
      Ahoy.logger ||= Rails.logger

      # allow Devise to be loaded after Ahoy
      require "ahoy/warden" if defined?(Warden)
    end

    # for importmap
    initializer "ahoy.importmap" do |app|
      if app.config.respond_to?(:assets) && defined?(Importmap) && defined?(Sprockets)
        app.config.assets.precompile << "ahoy.js"
      end
    end
  end

  module QuietLogger
    def call(env)
      if Ahoy.quiet && env["PATH_INFO"].start_with?("/ahoy/") && logger.respond_to?(:silence)
        logger.silence { super(env) }
      else
        super
      end
    end
  end
end

require "rails/rack/logger"

Rails::Rack::Logger.prepend(Ahoy::QuietLogger)
