require "rails"
require "action_controller/railtie"

module Views
  class Railtie < ::Rails::Railtie
    initializer :views do
      module ::ActionController
        module ApiRendering
          include ActionView::Rendering
        end
      end

      ActiveSupport.on_load :action_controller_api do
        include ActionController::Helpers
        include ActionController::ImplicitRender
        helper_method :combined_fragment_cache_key
        helper_method :view_cache_dependencies
      end
    end
  end
end

class App < Rails::Application
  config.load_defaults 8.1
  config.eager_load = true
  config.enable_reloading = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "x" * 64
  config.hosts.clear
end
