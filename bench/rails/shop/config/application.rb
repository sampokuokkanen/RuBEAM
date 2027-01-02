require "rails"
require "action_controller/railtie"
require "active_record/railtie"

class ShopApp < Rails::Application
  config.load_defaults 8.1
  config.root = File.expand_path("..", __dir__)
  # (behind a server, as an app in production)
  config.eager_load = ENV["RACK_ENV"] == "production"
  config.enable_reloading = false
  config.logger = Logger.new(IO::NULL)
  config.log_level = :warn
  config.secret_key_base = "x" * 64
  config.hosts.clear
  config.session_store :cookie_store, key: "_shop"
  config.active_record.maintain_test_schema = false
  config.action_dispatch.show_exceptions = :none
end
