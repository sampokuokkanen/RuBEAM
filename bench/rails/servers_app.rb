# The bench app for comparing servers (servers.sh): its pages, one that waits
# and two that compute, and one with more queries.
require_relative "app"

class WorkController < ActionController::Base
  # 50 ms of waiting, as for another service
  def wait
    sleep 0.05
    render plain: "waited"
  end

  # 200 ms of computing: by the clock, so it's as long on every server
  def busy
    till = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.2
    n = 0
    n += 1 while Process.clock_gettime(Process::CLOCK_MONOTONIC) < till
    render plain: "computed"
  end

  # A fixed amount of Ruby work (a few ms): unlike busy, the faster server
  # answers more
  def compute
    squares = (1..20_000).map { |i| i * i % 1_000 }
    words = squares.first(2_000).map { |n| "w#{n % 97}" }
    counts = words.tally
    render plain: "#{squares.sum} #{counts.size} #{counts.values.max} #{fib(20)}"
  end

  # ten queries of the kinds a page makes
  def queries
    posts = (1..6).map { |i| Post.find(i) }
    count = Post.count
    last = Post.order(:id).last
    titles = Post.connection_pool.with_connection { |c| c.select_rows("SELECT id, title FROM posts ORDER BY id LIMIT 5") }
    named = Post.find_by_sql("SELECT * FROM posts WHERE id > 7")
    render plain: [posts.map(&:title), count, last.id, titles.size, named.size].inspect
  end

  private

  def fib(n) = n < 2 ? n : fib(n - 1) + fib(n - 2)
end

ROUTES.draw do
  resources :posts, only: [:index, :show]
  get "/wait", to: "work#wait"
  get "/busy", to: "work#busy"
  get "/compute", to: "work#compute"
  get "/queries", to: "work#queries"
end
