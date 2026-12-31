# Jbuilder's railtie: view helpers in ActionController::API, from an initializer.
require "rails"
require "action_controller/railtie"
require "rack/mock"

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
  config.eager_load = true
  config.enable_reloading = false
  config.secret_key_base = "x" * 64
  config.logger = Logger.new(nil)
  config.hosts.clear
  config.load_defaults 8.1
end

App.initialize!
App.routes.draw { get "notes" => "notes#index" }

class NotesController < ActionController::API
  helper_method :shout

  def index = render(plain: "#{shout("notes")} #{self.class._helper_methods.inspect}")

  private
    def shout(text) = "#{text.upcase}!"
end

class PagesController < ActionController::Base
end

p ActionController::API._helper_methods
p PagesController._helper_methods.include?(:combined_fragment_cache_key)
status, _, body = App.call(Rack::MockRequest.env_for("/notes"))
puts "#{status} #{body.each.to_a.join}"
