# An engine's helpers in every view (`helper Pane::Engine.helpers`), a module
# included by `send` in a load hook, and one defined in an initializer.
require "rails"
require "action_controller/railtie"
require "pane"
require "rack/mock"

class PaneApp < Rails::Application
  config.root = __dir__
  config.enable_reloading = false
  config.eager_load = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "x" * 64
  config.hosts.clear
end

PaneApp.initialize!

class HomeController < ActionController::Base
  def index
    @title = title_of("home")
    render inline: "<h1><%= @title %></h1><%= pane_frame(1) { pane_row('a', '<b>') } %>"
  end
end

PaneApp.routes.draw { root "home#index" }
response = Rack::MockRequest.new(PaneApp).get("/", "HTTP_HOST" => "localhost")
puts response.status, response.body
puts Pane::Late.word
p HomeController.include?(Pane::Titled)
