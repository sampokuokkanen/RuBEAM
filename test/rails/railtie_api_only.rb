# An API-only app: ActionController::API, booted by its railtie
require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "rack/mock"

ENV["DATABASE_URL"] = "sqlite3::memory:"
class App < Rails::Application
  config.eager_load = true
  config.enable_reloading = false
  config.secret_key_base = "x" * 64
  config.logger = Logger.new(nil)
  config.hosts.clear
  config.load_defaults 8.1
  config.api_only = true
end

App.initialize!
App.routes.draw { resources :posts }

class Post < ActiveRecord::Base
  validates :title, presence: true
end

class ApplicationController < ActionController::API
  rescue_from(ActiveRecord::RecordNotFound) { |e| render json: { error: e.model }, status: :not_found }
end

class PostsController < ApplicationController
  before_action :set_post, only: %i[show update destroy]

  def index = render(json: Post.order(:id))
  def show = render(json: @post)

  def create
    post = Post.new(post_params)
    if post.save
      render json: post, status: :created, location: post_url(post)
    else
      render json: post.errors, status: :unprocessable_content
    end
  end

  def update
    @post.update!(post_params)
    redirect_to post_path(@post), status: :see_other
  end

  def destroy
    @post.destroy
    head :no_content
  end

  private
    def set_post = @post = Post.find(params.expect(:id))
    def post_params = params.expect(post: [:title])
end

ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:posts) { |t| t.string :title } }

def ask(method, path, body = nil)
  options = { method: method }
  options.merge!(input: body.to_json, "CONTENT_TYPE" => "application/json") if body
  status, headers, response = App.call(Rack::MockRequest.env_for(path, options))
  text = +""
  response.each { |s| text << s }
  puts "#{method} #{path}: #{status} #{headers["content-type"].inspect} #{headers["location"].inspect} #{text}"
end

ask "GET", "/posts"
ask "POST", "/posts", { post: { title: "one", id: 7 } }
ask "POST", "/posts", { title: "wrapped" }
ask "POST", "/posts", { post: { title: "" } }
ask "GET", "/posts/1"
ask "GET", "/posts/9"
ask "PATCH", "/posts/1", { post: { title: "two" } }
ask "DELETE", "/posts/2"
ask "GET", "/posts"
ask "GET", "/nope"
p App.middleware.map(&:name).grep(/Cookies|Session|Flash/)
