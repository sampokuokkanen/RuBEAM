# ActionController::API of an application's controllers, loaded after the initializer whose hook
# includes view helpers in it (Jbuilder's railtie)
require_relative "api_app/config/application"
Rails.application.initialize!
require "rack/mock"
p ActionController::API._helper_methods
p Rack::MockRequest.new(Rails.application).get("/notes").body
