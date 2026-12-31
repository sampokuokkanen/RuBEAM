# A callback given in a load hook, under a condition: its block runs with the job's self (Sentry's railtie does this)
require "rails"
require "action_controller/railtie"
require "active_job/railtie"
module Reporter
  class << self
    def registered? = @r
    def registered! = @r = true
  end
end
module Ext
  def perform_now
    puts "ext"
    super
  end
end
class Rt < Rails::Railtie
  initializer "rt.jobs", before: :eager_load! do
    ActiveSupport.on_load(:active_job) do
      prepend Ext
      unless Reporter.registered?
        around_enqueue do |job, block|
          puts "enqueue #{job.class}"
          block.call
        end
        Reporter.registered!
      end
    end
  end
end
class App < Rails::Application
  config.load_defaults 8.1
  config.eager_load = true
  config.enable_reloading = false
  config.logger = Logger.new(nil)
  config.active_job.queue_adapter = :inline
end
class AppJob < ActiveJob::Base
end
class OneJob < AppJob
  before_enqueue { puts "before" }
  def perform(x) = puts("one #{x}")
end
App.initialize!
OneJob.perform_later(1)
