# alert, notice and an application's own flash types: private methods that
# add_flash_types writes with class_eval, and view helpers of the same names.
require "action_controller"
require "action_dispatch/middleware/flash"

module Rails
  class Railtie; end
end

class ApplicationController < ActionController::Base
  self.view_paths = [File.join(__dir__, "app/views")]
end

class NotesController < ApplicationController
  add_flash_types :warning
  # (what the request's flash holds, and what of it the next one gets)
  after_action { p flash.to_hash, flash.to_session_value }

  def index
    flash[:notice] = "saved <ok>"
    flash[:alert] = "careful"
    flash[:warning] = "odd"
    render plain: [notice, alert, warning].inspect
  end

  def view
    flash[:notice] ||= "saved <ok>"
    flash[:warning] = "odd"
    render inline: "<p><%= notice %></p><p><%= warning %></p><p><%= alert.inspect %></p>"
  end

  # for this request only, and kept for the next
  def now
    flash.now[:notice] = "now"
    flash.now.alert = "now too"
    flash[:warning] = "next"
    render plain: [notice, alert, warning].inspect
  end

  def leave
    redirect_to "/notes", warning: "moved", notice: "bye"
  end
end

# what a flash asks of a session
class Session < Hash
  def enabled? = true
  def loaded? = true
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/notes" => "notes#index"
  get "/notes/view" => "notes#view"
  get "/notes/now" => "notes#now"
  get "/notes/leave" => "notes#leave"
  # (private methods aren't actions)
  get "/notes/warning" => "notes#warning"
  get "/notes/alert" => "notes#alert"
end

def hit(path, session = Session.new)
  env = Rack::MockRequest.env_for(path, "rack.session" => session)
  status, headers, body = ROUTES.call(env)
  out = +""
  body.each { |s| out << s }
  puts "GET #{path} -> #{status} #{headers["location"]}", out
rescue => e
  puts "GET #{path}: #{e.class}: #{e.message.lines.first}"
end

%w(/notes /notes/view /notes/now /notes/leave /notes/warning /notes/alert).each { |path| hit path }

# what an earlier request left
session = Session.new
session["flash"] = { "discard" => [], "flashes" => { "notice" => "from before" } }
hit "/notes/view", session

p NotesController.action_methods.to_a.sort
c = NotesController.new
p c.respond_to?(:alert), c.respond_to?(:alert, true), c.respond_to?(:warning)
p NotesController._flash_types
