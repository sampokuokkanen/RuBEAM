# Time one page per request, each request in a fresh process as the server runs
# it (BEAM process; a thread in CRuby). Prints the best and all of 5 rounds.
#   P=/posts N=300 ./corundum --compile <-I flags> bench/rails/request.rb
require_relative "app"
require "stringio"

def env_for(path)
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
    "rack.input" => StringIO.new(""), "rack.errors" => STDERR }
end

def req(path) = ROUTES.call(env_for(path))[2].each { |x| x }
ActiveRecord::Base.connection_handler.clear_active_connections!

def one(path)
  Thread.new do
    req(path)
    ActiveRecord::Base.connection_handler.clear_active_connections!
  end.join
end

def run(path, n)
  i = 0
  while i < n
    one(path)
    i += 1
  end
end

path = ENV["P"] || "/posts"
n = (ENV["N"] || "300").to_i
run(path, (ENV["W"] || "50").to_i)
rounds = (ENV["ROUNDS"] || "5").to_i.times.map do
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  run(path, n)
  ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000 / n).round
end
STDERR.puts "#{path}: best #{rounds.min} us, all #{rounds.inspect}" unless rounds.empty?
