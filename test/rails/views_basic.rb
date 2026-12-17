# ActionController::Base rendering ERB templates with a layout and partials.
require "action_controller"

module Rails
  class Railtie; end
end

POSTS = [
  { id: 1, title: "first <post>", votes: 3 },
  { id: 2, title: "second & last", votes: 9 }
]

class ApplicationController < ActionController::Base
  self.view_paths = [File.join(__dir__, "app/views")]
end

module PostsHelper
  def pluralize_votes(n) = "#{n} #{n == 1 ? "vote" : "votes"}"
end

class PostsController < ApplicationController
  helper PostsHelper

  def index
    @posts = POSTS
  end

  def show
    @post = POSTS.find { |p| p[:id] == params[:id].to_i }
  end

  def empty
    @posts = []
    render :index
  end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/posts" => "posts#index"
  get "/posts/empty" => "posts#empty"
  get "/posts/:id" => "posts#show"
end

def hit(path)
  status, headers, body = ROUTES.call(Rack::MockRequest.env_for(path))
  out = +""
  body.each { |s| out << s }
  puts "GET #{path} -> #{status} #{headers["content-type"]}"
  puts out
end

hit "/posts"
hit "/posts/2"
hit "/posts/empty"
