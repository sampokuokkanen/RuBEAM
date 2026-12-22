# What controller callbacks cost: one action through routing, with no
# callbacks, three and six before_actions, and before + after + around.
# Each run in a fresh thread, as a request is. Prints the best of ROUNDS.
#   N=2000 ./corundum <-I flags> bench/rails/callbacks.rb   (or: ruby -I…)
require "action_controller"
require "stringio"

class NoneController < ActionController::Base
  def show = render(plain: "ok")
end

class ThreeController < ActionController::Base
  before_action :a
  before_action :b, only: :show
  before_action :c, unless: -> { false }
  def show = render(plain: "ok")

  private

  def a = (@a = 1)
  def b = (@b = 2)
  def c = (@c = 3)
end

class SixController < ThreeController
  before_action :d
  before_action :e, if: :e?
  before_action { @f = 6 }
  private

  def d = (@d = 4)
  def e = (@e = 5)
  def e? = true
end

class MixedController < ActionController::Base
  before_action :a
  after_action :b
  around_action :c
  def show = render(plain: "ok")

  private

  def a = (@a = 1)
  def b = (@b = 2)
  def c = (@c = 3; yield)
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/none", to: "none#show"
  get "/three", to: "three#show"
  get "/six", to: "six#show"
  get "/mixed", to: "mixed#show"
end

def env_for(path)
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
    "rack.input" => StringIO.new(""), "rack.errors" => STDERR }
end

def time(path, n)
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  i = 0
  while i < n
    Thread.new { ROUTES.call(env_for(path))[2].each { |x| x } }.join
    i += 1
  end
  ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000 / n).round
end

paths = %w(/none /three /six /mixed)
paths.each { |p| raise "#{p}: #{ROUTES.call(env_for(p)).inspect}" unless ROUTES.call(env_for(p))[0] == 200 }
n = (ENV["N"] || "1000").to_i
rounds = (ENV["ROUNDS"] || "3").to_i
paths.each { |p| time(p, 50) }
paths.each do |p|
  best = rounds.times.map { time(p, n) }.min
  STDERR.puts "#{p.ljust(8)} #{best.to_s.rjust(6)} us"
end
