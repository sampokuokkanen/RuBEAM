Rails.autoloaders.main.on_load("PagesController") do |controller|
  controller.include Greets
  controller.before_action :greet, only: :show
end

ActiveSupport.on_load(:action_controller_base) do
  Rails.application.config.x.order << "on_load"
end
