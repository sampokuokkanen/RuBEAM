require "rails"
require "active_record/railtie"
require "active_job/railtie"
require "action_controller/railtie"
require "noticed"

class App < Rails::Application
  config.load_defaults 8.1
  config.eager_load = true
  config.enable_reloading = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "x" * 64
  config.active_job.queue_adapter = :inline
end
