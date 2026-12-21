# A Rails application booted through railties, as `rails new` makes one
# (minus the files): Rails.application with its default middleware stack.
ENV["DATABASE_URL"] ||= "sqlite3:#{ENV["APP_DB"] || ":memory:"}"
require "rails"
require "active_record/railtie"
require "action_controller/railtie"

class BenchApp < Rails::Application
  config.root = __dir__
  config.eager_load = false
  config.enable_reloading = false
  config.secret_key_base = "x" * 64
  config.logger = Logger.new(nil)
  config.hosts.clear
  config.active_support.deprecation = :silence
end

BenchApp.initialize!

class PingController < ActionController::Base
  def index = render(plain: "ok")
end

BenchApp.routes.draw { get "/ping", to: "ping#index" }

def env_for(path)
  Rack::MockRequest.env_for(path)
end

if $0 == __FILE__
  puts BenchApp.middleware.map(&:inspect)
  status, headers, body = BenchApp.call(env_for("/ping"))
  p status, headers["content-type"]
  body.each { |x| p x }
end
