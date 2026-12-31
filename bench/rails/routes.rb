# Nested routes: finding one, and the URL helpers that write them. Nanoseconds a call, the
# best of ROUNDS; each round runs in a fresh thread, as a request does.
#   ./rubeam --compile <-I flags> bench/rails/routes.rb   (or: ruby --yjit -I…)
require "action_dispatch"
require "action_controller"

module Rails
  class Railtie; end
end

OK = ->(_env) { [200, {}, []] }
Row = Struct.new(:id) do
  def to_param = id.to_s
  def self.model_name = ActiveModel::Name.new(self, nil, "Row")
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  # (as many as an application has)
  30.times do |i|
    resources :"shops#{i}", controller: "x" do
      resources :shelves, controller: "x" do
        resources :books, controller: "x"
      end
    end
  end

  resources :countries, only: :show, to: OK do
    resources :regions, only: :show, to: OK do
      resources :towns, only: :show, to: OK do
        resources :streets, only: :show, to: OK do
          get "map", to: OK
        end
      end
    end
  end
  get "/about", to: OK, as: :about
end

HELPERS = ROUTES.url_helpers
URL = { host: "example.com" }.freeze
A, B, C, D = [1, 22, 333, 4444].map { |i| Row.new(i) }

def env_for(path)
  { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http" }
end

PIECES = {
  "an env alone" => -> { env_for("/about") },
  "find /about" => -> { ROUTES.call(env_for("/about")) },
  "find 1 deep" => -> { ROUTES.call(env_for("/countries/1")) },
  "find 4 deep" => -> { ROUTES.call(env_for("/countries/1/regions/22/towns/333/streets/4444")) },
  "find none, 4 deep" => -> { ROUTES.call(env_for("/countries/1/regions/22/towns/333/lanes/4444")) },
  "about_path" => -> { HELPERS.about_path },
  "country_path(id)" => -> { HELPERS.country_path(1) },
  "country_path(record)" => -> { HELPERS.country_path(A) },
  "4 deep, ids" => -> { HELPERS.country_region_town_street_path(1, 22, 333, 4444) },
  "4 deep, records" => -> { HELPERS.country_region_town_street_path(A, B, C, D) },
  "4 deep, a query" => -> { HELPERS.country_region_town_street_path(1, 22, 333, 4444, page: 2) },
  "4 deep, _url" => -> { HELPERS.country_region_town_street_url(1, 22, 333, 4444, host: "example.com") },
}

def round(f, n)
  Thread.new do
    i = 0
    while i < 200
      f.call
      i += 1
    end
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
    i = 0
    while i < n
      f.call
      i += 1
    end
    (Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - t) / n
  end.value
end

if ENV["CHECK"]
  PIECES.each { |name, f| puts "#{name}: #{f.call.inspect}" unless name == "an env alone" }
else
  n = (ENV["N"] || "2000").to_i
  PIECES.each do |name, f|
    puts "#{name}: #{(1..(ENV["ROUNDS"] || "5").to_i).map { round(f, n) }.min}"
  end
end
