# Where a request's time goes: each piece timed alone, each run in a fresh
# process (thread) as a request is. Prints the best of ROUNDS per piece.
#   APP_DB=/tmp/x.db N=300 ./corundum --compile <-I flags> bench/rails/phases.rb   (or: ruby -I…)
# APP_DB is needed: with the default :memory:, each connection opens its own empty database.
require_relative "app"
require "stringio"

class PingController < ActionController::Base
  def plain = render(plain: "ok")
end

PING = ActionDispatch::Routing::RouteSet.new
PING.draw do
  get "/plain", to: "ping#plain"
end

def env_for(path)
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
    "rack.input" => StringIO.new(""), "rack.errors" => STDERR }
end

def body(r) = r[2].each { |x| x }

PIECES = {
  "empty thread" => -> {},
  "Post.order(:id).to_a" => -> { Post.order(:id).to_a },
  "Post.find(3)" => -> { Post.find(3) },
  "Post.where(id: 3).to_a" => -> { Post.where(id: 3).to_a },
  "10 posts' titles (loaded)" => -> { Post.order(:id).to_a.each { |p| p.title } },
  "render index, no layout (posts loaded)" => -> { ps = Post.order(:id).to_a; PostsController.render(:index, assigns: { posts: ps, title: "All posts" }, layout: false) },
  "render index (posts loaded)" => -> { ps = Post.order(:id).to_a; PostsController.render(:index, assigns: { posts: ps, title: "All posts" }) },
  "render 10 rows' partial (posts loaded)" => -> { ps = Post.order(:id).to_a; PostsController.render(partial: "posts/row", collection: ps, as: :post) },
  "render plain text" => -> { PostsController.render(plain: "ok") },
  "route + controller, render plain" => -> { body(PING.call(env_for("/plain"))) },
  "GET /posts/3" => -> { body(ROUTES.call(env_for("/posts/3"))) },
  "GET /posts" => -> { body(ROUTES.call(env_for("/posts"))) },
}

def one(f)
  Thread.new do
    f.call
    ActiveRecord::Base.connection_handler.clear_active_connections!
  end.join
end

def time(f, n)
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  i = 0
  while i < n
    one(f)
    i += 1
  end
  ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000 / n).round
end

# PIECE=<substring>: only the pieces whose name has it (to profile one)
pieces = ENV["PIECE"] ? PIECES.select { |name, _| name.include?(ENV["PIECE"]) } : PIECES
n = (ENV["N"] || "300").to_i
rounds = (ENV["ROUNDS"] || "3").to_i
pieces.each_value { |f| time(f, 30) }
pieces.each do |name, f|
  best = rounds.times.map { time(f, n) }.min
  STDERR.puts "#{name.ljust(36)} #{best.to_s.rjust(6)} us"
end
