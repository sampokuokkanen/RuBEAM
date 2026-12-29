require "rails"
require "active_record/railtie"
require "active_job/railtie"
require "logger"
require "solid_queue"

class QueueApp < Rails::Application
  config.root = File.expand_path("..", __dir__)
  config.eager_load = false
  config.enable_reloading = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "x" * 32
  config.active_job.queue_adapter = :solid_queue
  config.active_record.maintain_test_schema = false
end
