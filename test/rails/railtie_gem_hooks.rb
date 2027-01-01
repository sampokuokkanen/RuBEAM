# A gem's railtie, required if Rails::Railtie is there: what its initializers' load hooks include is in the classes
require "rails"
require "action_controller/railtie"
require_relative "hooks_gem/lib/llm"
class App < Rails::Application
  config.load_defaults 8.1
  config.eager_load = true
  config.enable_reloading = false
  config.logger = Logger.new(nil)
end
App.initialize!
p ActionView::Base.include?(LLM::ChatHelper), ActionView::Base.empty.chat_box
class PagesController < ActionController::Base
  p acts_as_chat
end
p LLM::Acts.store
p LLM::Box.new.boxed, LLM::Box.new.name, LLM::Shop.new.boxed
