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

  # a collection's counter and iteration locals, with and without a spacer
  def numbered
    render partial: "posts/entry", collection: POSTS + POSTS, as: :entry
  end

  def spaced
    render partial: "posts/entry", collection: POSTS, as: :entry, spacer_template: "posts/spacer"
  end

  # an error in an item's template, wrapped as Rails wraps it
  def broken
    render partial: "posts/broken", collection: POSTS, as: :entry
  end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/posts" => "posts#index"
  get "/posts/empty" => "posts#empty"
  get "/posts/numbered" => "posts#numbered"
  get "/posts/spaced" => "posts#spaced"
  get "/posts/broken" => "posts#broken"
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
hit "/posts/numbered"
hit "/posts/spaced"
begin
  hit "/posts/broken"
rescue => e
  puts e.class, e.message, e.cause.class
end

# LookupContext#formats=: deduplicated, validated, :js gets :html, "*/*" expands
def lookup_context = PostsController.new.lookup_context
lc = lookup_context
lc.formats = [:js]
p lc.formats, lc.html_fallback_for_js
lc.formats = [:text, :html, :text]
p lc.formats, lc.html_fallback_for_js
lc.formats = [:json, "*/*"]
p lc.formats.first(3), lc.formats.size == lc.formats.uniq.size
2.times do
  lc.formats = [:html, :nope]
rescue ArgumentError => e
  p e.message
end
p [:a, :b, :a] | [:b, :c], [1, 1.0, "x", 1] & [1, "x"], [1, 1.0, 1, "a", "a"].uniq, [[1], [1], [2]].uniq
