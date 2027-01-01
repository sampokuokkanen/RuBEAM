# What Jbuilder's railtie does: view helpers in ActionController::API, once it's loaded.
require "action_controller"
require "action_view"

ActiveSupport.on_load :action_controller_api do
  include ActionController::Helpers
  include ActionController::ImplicitRender
  helper_method :combined_fragment_cache_key
  helper_method :view_cache_dependencies
end

class NotesController < ActionController::API
  helper_method :shout

  def index = render(plain: "#{shout("notes")} #{self.class._helper_methods.inspect}")

  private
    def shout(text) = "#{text.upcase}!"
end

class OtherController < ActionController::API
  def index = render(plain: self.class._helper_methods.inspect)
end

p ActionController::API.respond_to?(:helper_method)
p ActionController::API._helper_methods
[NotesController, OtherController].each do |c|
  status, _, body = c.action(:index).call(Rack::MockRequest.env_for("/"))
  puts "#{status} #{body.each.to_a.join}"
end
