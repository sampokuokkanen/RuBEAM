Rails.autoloaders.main.on_load("PagesController") do |controller|
  controller.include Greets
  controller.before_action :greet, only: :show
end

# (as Campfire does for Sentry's)
ActiveSupport.on_load(:connection) do
  Tracing::Wrapped.send(:public, :open)
end

ActiveSupport.on_load(:action_controller_base) do
  Rails.application.config.x.order << "on_load"
end
