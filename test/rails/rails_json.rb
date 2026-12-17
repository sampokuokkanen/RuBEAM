# A JSON API from route to database and back: ActionController::API over
# ActiveRecord on SQLite.
require "active_record"
require "action_controller"

module Rails
  class Railtie; end
end

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ENV["APP_DB"] || ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :posts, force: true do |t|
    t.string :title, null: false
    t.integer :votes, default: 0
  end
end

class Post < ActiveRecord::Base
  validates :title, presence: true, length: { maximum: 20 }
  scope :popular, -> { where("votes > ?", 5) }
end

Post.create!(title: "first", votes: 3)
Post.create!(title: "second", votes: 9)

class PostsController < ActionController::API
  before_action :set_post, only: [:show, :update, :destroy]
  rescue_from ActiveRecord::RecordNotFound do |e|
    render json: { error: "not found", model: e.model }, status: :not_found
  end

  def index
    posts = params[:popular] ? Post.popular : Post.order(:id)
    render json: posts
  end

  def show
    render json: @post
  end

  def create
    post = Post.new(post_params)
    if post.save
      render json: post, status: :created, location: "/posts/#{post.id}"
    else
      render json: { errors: post.errors.full_messages }, status: :unprocessable_content
    end
  end

  def update
    if @post.update(post_params)
      render json: @post.as_json(only: [:id, :votes])
    else
      render json: @post.errors, status: :unprocessable_content
    end
  end

  def destroy
    @post.destroy!
    head :no_content
  end

  private
    def set_post
      @post = Post.find(params[:id])
    end

    def post_params
      params.require(:post).permit(:title, :votes)
    end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw { resources :posts, only: [:index, :show, :create, :update, :destroy] }

def hit(verb, path, json = nil)
  env = Rack::MockRequest.env_for(path, method: verb, input: json && json.to_json, "CONTENT_TYPE" => json && "application/json")
  status, headers, body = ROUTES.call(env)
  out = +""
  body.each { |s| out << s }
  body.close if body.respond_to?(:close)
  puts "#{verb} #{path} -> #{status} #{headers["content-type"].inspect} #{headers["location"].inspect} #{out}"
end

hit "GET", "/posts"
hit "GET", "/posts?popular=1"
hit "GET", "/posts/1"
hit "GET", "/posts/99"
hit "POST", "/posts", { post: { title: "third", votes: 1, id: 50 } }
hit "POST", "/posts", { post: { title: "" } }
hit "PATCH", "/posts/3", { post: { votes: 7 } }
hit "PATCH", "/posts/3", { post: { title: "x" * 21 } }
hit "GET", "/posts?popular=1"
hit "DELETE", "/posts/3"
hit "GET", "/posts/3"
hit "GET", "/posts"
