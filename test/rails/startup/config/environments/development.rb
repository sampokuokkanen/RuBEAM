require_relative "../../lib/rails_ext/shout"

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.x.order << "environment"
  shout = Shout.new("dev")
  config.x.greeting = "dev!"
  config.after_initialize { config.x.order << "after_initialize #{shout}" }
end
