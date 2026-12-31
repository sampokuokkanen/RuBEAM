# a subscriber of the request's own event, which ends when the response's body is closed
require "rails"
require "action_controller/railtie"

class App < Rails::Application
  config.eager_load = true
  config.enable_reloading = false
  config.hosts.clear
  config.secret_key_base = "x" * 40
  config.logger = Logger.new(nil)
end

class PlainController < ActionController::Base
  def index = render(plain: "here")
end

App.initialize!
App.routes.draw { root "plain#index" }

ActiveSupport::Notifications.subscribe("request.action_dispatch") do |event|
  puts "#{event.name} #{event.payload[:request].path} #{event.duration >= 0}"
end
ActiveSupport::Notifications.subscribe("request.action_dispatch") do |name, start, finish, _id, payload|
  puts "#{name} #{payload[:request].request_method} #{finish >= start}"
end

2.times do
  status, _, body = App.call(Rack::MockRequest.env_for("/"))
  puts "answered #{status}"
  body.each { |s| puts s }
  body.close
end
