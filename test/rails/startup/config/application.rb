require "rails"
require "action_controller/railtie"

require_relative "../lib/tracing"

module Startup
  class Application < Rails::Application
    config.load_defaults 8.1
    config.autoload_lib(ignore: %w[rails_ext])
    config.secret_key_base = "0" * 64
    config.logger = Logger.new(nil)
    config.x.order = ["application"]
  end
end
