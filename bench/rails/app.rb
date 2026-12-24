# HTML pages from route to database and back: ActionController::Base with ERB
# views and a layout, over ActiveRecord on SQLite.
require "active_record"
require "action_controller"

module Rails
  class Railtie; end
end

# (the schema cache: Corundum compiles the models' attribute readers from it,
# and Rails reads the tables' columns from it. DUMP_SCHEMA=1 writes it anew;
# NO_SCHEMA_CACHE=1 leaves Rails to ask the database, for a build that can't
# read it)
SCHEMA_CACHE = File.join(__dir__, "db/schema_cache.yml")
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ENV["APP_DB"] || ":memory:", schema_cache_path: (SCHEMA_CACHE unless ENV["NO_SCHEMA_CACHE"]),
                                        **(ENV["POOL"] ? { pool: ENV["POOL"].to_i } : {}))
ActiveRecord::Schema.verbose = false
SEED = ENV["SEED"] != "0"
if SEED
  ActiveRecord::Schema.define do
    create_table :posts, force: true do |t|
      t.string :title, null: false
      t.integer :votes, default: 0
    end
  end
end

if ENV["DUMP_SCHEMA"]
  require "fileutils"
  ActiveRecord::Base.connection_pool.schema_cache.dump_to(SCHEMA_CACHE)
  exit
end

class Post < ActiveRecord::Base
  validates :title, presence: true, length: { maximum: 40 }
end

10.times { |i| Post.create!(title: "post <#{i}> & more", votes: i * 3) } if SEED

module PostsHelper
  def vote_label(n) = n == 1 ? "1 vote" : "#{n} votes"
end

class ApplicationController < ActionController::Base
  self.view_paths = [File.join(__dir__, "app/views")]
end

class PostsController < ApplicationController
  helper PostsHelper

  def index
    @posts = Post.order(:id).to_a
    @title = "All posts"
  end

  def show
    @post = Post.find(params[:id])
    @title = @post.title
  end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw { resources :posts, only: [:index, :show] }
