# An app that boots with the logger Rails makes itself: log/test.log, tagged and
# broadcast, its directory made on the way.
ENV["RAILS_ENV"] = "test"
require "rails"
require "action_controller/railtie"
require "fileutils"

ROOT = "/tmp/corundum_railtie_logger_#{Process.pid}"
FileUtils.mkdir_p(ROOT)

class App < Rails::Application
  config.root = ROOT
  config.eager_load = false
  config.enable_reloading = false
  config.secret_key_base = "x" * 64
  config.logger = nil
  config.log_level = :info
end
App.initialize!

p Rails.env, Rails.logger.class, Rails.logger.level
Rails.logger.info("booted é")
Rails.logger.debug("not at this level")
Rails.logger.tagged("req-1") { Rails.logger.info("tagged") }
Thread.new { Rails.logger.tagged("req-2") { Rails.logger.warn("in a request's thread") } }.join
puts File.read(File.join(ROOT, "log/test.log"))
FileUtils.rm_rf(ROOT)
