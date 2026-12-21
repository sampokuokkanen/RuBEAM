# The middleware stack of bench/rails_app/app.rb, timed a layer at a time:
# /ping through the stack from each middleware down, each request in a fresh
# process (BEAM process; a thread in CRuby). A middleware's own cost is its
# row minus the next one.
#   ./corundum --compile <-I flags, with railties> bench/rails_app/stack.rb
#   ruby --yjit <-I flags> bench/rails_app/stack.rb
#   N=500 ROUNDS=5 TOP=1 (only the whole stack)
require_relative "app"
require "stringio"

def ping_env
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/ping", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
    "REMOTE_ADDR" => "127.0.0.1", "rack.input" => StringIO.new(""), "rack.errors" => STDERR }
end

def one(app)
  Thread.new do
    _, _, body = app.call(ping_env)
    body.each { |x| x }
    body.close if body.respond_to?(:close)
  end.join
end

def best(app, n, rounds)
  n.times { one(app) }
  rounds.times.map do
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    n.times { one(app) }
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000 / n
  end.min
end

chain = []
m = BenchApp.instance.app
while m.instance_variable_defined?(:@app)
  chain << m
  m = m.instance_variable_get(:@app)
end
chain << m # the routes

n = (ENV["N"] || "300").to_i
rounds = (ENV["ROUNDS"] || "5").to_i
layers = ENV["TOP"] ? [chain.first] : chain
times = layers.map { |app| best(app, n, rounds) }
times.each_with_index do |t, i|
  own = i + 1 < times.size ? t - times[i + 1] : t
  STDERR.puts format("%-50s %7.1f us  (own %6.1f)", layers[i].class.name, t, own)
end
