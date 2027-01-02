# A Rails application of an ordinary kind, for timing whole requests: 190 routes (nested, namespaced,
# some with a locale), the middleware Rails gives an app, a session, filters, records from
# SQLite and pages full of links to nested routes. Each request runs in a fresh process, as the
# server runs it (a thread in CRuby). Prints each page's best round and all of them.
#   N=200 ROUNDS=5 ./rubeam --compile <-I flags> bench/rails/shop.rb     (see shop.sh)
ENV["DATABASE_URL"] = "sqlite3:#{ENV["SHOP_DB"] || "/tmp/rubeam_shop.db"}"
require "stringio"
require "digest"
require_relative "shop/config/environment"

require_relative "shop/db/seeds"

PAGES = {
  "/shops" => {}, "/shops/2-shop-1" => {}, "/shops/2-shop-1/products/25" => {}, "/shops/2-shop-1/products/25/data" => {},
  "/ja/guides" => {}, "/things7/3/parts/4" => {}, "/admin/orders" => { "HTTP_X_ADMIN" => "yes" }
}

def env_for(path, more)
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http", "REMOTE_ADDR" => "127.0.0.1",
    "HTTP_ACCEPT" => "text/html", "rack.input" => StringIO.new(""), "rack.errors" => STDERR }.merge(more)
end

def ask(path, more)
  status, headers, body = Rails.application.call(env_for(path, more))
  text = +""
  body.each { |part| text << part }
  body.close if body.respond_to?(:close)
  [status, headers["content-type"], text]
end

def timed(path, more, n)
  n.times { Thread.new { ask(path, more) }.join }
end

# the pages, for comparing with CRuby's
if ENV["SHOW"]
  PAGES.each do |path, more|
    status, type, text = Thread.new { ask(path, more) }.value
    puts "#{path} #{status} #{type.inspect} #{text.bytesize} #{Digest::MD5.hexdigest(text.gsub(/csrf-token" content="[^"]*"/, ""))}"
    puts text if ENV["SHOW"] == path
  end
  exit
end

n = (ENV["N"] || "200").to_i
puts "#{Rails.application.routes.routes.size} routes"
PAGES.each do |path, more|
  next if ENV["P"] && ENV["P"] != path
  timed(path, more, (ENV["W"] || "100").to_i)
  # (RuBEAM publishes what dispatch found half a second after the last of it, as a server soon has it)
  sleep 1.1
  timed(path, more, 20)
  rounds = (ENV["ROUNDS"] || "5").to_i.times.map do
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    timed(path, more, n)
    ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000 / n).round
  end
  puts "#{path}: best #{rounds.min} us, all #{rounds.inspect}"
end
