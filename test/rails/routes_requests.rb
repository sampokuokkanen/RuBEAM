# Requests to controllers as they come, each twice: the second finds its route, parameters
# and controller from `env` alone (RouteSet#call). And the URL helpers, by what they're given.
require "action_controller"
require "action_dispatch"
require "stringio"

module Rails
  class Railtie; end
end

class PagesController < ActionController::Base
  def show = render(plain: "#{request.request_method} #{request.path} #{params.to_unsafe_h.inspect} #{request.path_parameters.inspect} #{url_for(only_path: true)}")
  def pass = head(:not_found, "X-Cascade" => "pass")
  def late = render(plain: "late #{params[:id]} #{request.path_parameters.inspect}")
  def links = render(plain: [shop_path(3), shop_book_path(3, "a b"), shop_path(3, q: 1), shop_url(3), root_path].join(" "))

  # (Rails includes the helpers of its routes as an application boots)
  def _routes = ROUTES
  include ActionDispatch::Routing::RouteHelpers if defined?(ActionDispatch::Routing::RouteHelpers)
end

class LatinController < ActionController::Base
  param_encoding :show, :name, Encoding::ASCII_8BIT
  def show = render(plain: params[:name])
end

ROUTES = ActionDispatch::Routing::RouteSet.new
PagesController.include(ROUTES.url_helpers) unless defined?(ActionDispatch::Routing::RouteHelpers)
ROUTES.draw do
  root "pages#show"
  resources :shops, only: %i[show create update destroy], controller: "pages", action: "show" do
    resources :books, only: :show, controller: "pages"
  end
  get "/links", to: "pages#links"
  get "/num/:id", to: "pages#show", constraints: { id: /\d+/ }, as: :num
  get "/sub", to: "pages#show", constraints: { subdomain: "api" }
  get "/first/:id", to: "pages#pass"
  get "/first/:id", to: "pages#late", kind: "second"
  get "/files/*path", to: "pages#show"
  get "/latin/:name", to: "latin#show"
  get "/json/:id", to: "pages#show", defaults: { format: "json" }
  get "/none", to: "none#show"
  match "/any", to: "pages#show", via: :all
  get "/lambda/:id", to: ->(env) { [200, {}, [env["action_dispatch.request.path_parameters"].inspect]] }
  mount ->(env) { [200, {}, ["mounted #{env["SCRIPT_NAME"]} #{env["PATH_INFO"]}"]] }, at: "/inside"
end

def call(verb, path, more = {})
  env = { "REQUEST_METHOD" => verb, "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
          "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "www.example.com", "rack.url_scheme" => "http",
          "rack.input" => StringIO.new(""), "rack.errors" => STDERR }.merge(more)
  status, headers, body = ROUTES.call(env)
  text = +""
  body.each { |part| text << part }
  "#{status} #{headers["content-type"].inspect} #{headers["x-cascade"].inspect} #{text}"
rescue => e
  "#{e.class}: #{e.message.lines.first}"
end

[["GET", "/"], ["GET", "/shops/1"], ["GET", "/shops/1.json"], ["GET", "/shops/1/books/2"], ["GET", "/shops/1/books/2/"],
 ["GET", "//shops/1"], ["GET", "/shops/a%20b"], ["GET", "/shops/%E3%81%82"], ["GET", "/shops/%ff"], ["GET", "/shops/あ"], ["HEAD", "/shops/1"],
 ["PATCH", "/shops/1"], ["DELETE", "/shops/1"], ["POST", "/shops"], ["OPTIONS", "/shops/1"], ["NOPE", "/any"], ["OPTIONS", "/any"],
 ["GET", "/links"], ["GET", "/num/12"], ["GET", "/num/x"], ["GET", "/sub"], ["GET", "/first/9"], ["GET", "/files/a/b.txt"],
 ["GET", "/latin/x"], ["GET", "/json/1"], ["GET", "/none"], ["GET", "/any"], ["GET", "/lambda/3"],
 ["GET", "/inside/x/y"], ["GET", "/nothing"], ["GET", ""]].each do |verb, path|
  first = call(verb, path)
  puts "#{verb} #{path}: #{first}"
  again = call(verb, path)
  puts "  and again: #{again}" unless again == first
end
puts call("GET", "/sub", "HTTP_HOST" => "api.example.com")
puts call("GET", "/shops/1", "QUERY_STRING" => "id=2&x=3")
puts call("GET", "/shops/1", "action_dispatch.request.path_parameters" => { outer: "1" })
puts call("GET", "/links", "SCRIPT_NAME" => "/app")

Slug = Struct.new(:slug) { def to_param = slug }
HELPERS = ROUTES.url_helpers

def try
  yield.inspect
rescue => e
  e.class.to_s
end

[1, -5, 1.5, "x", "a b", "a/b", "é", "100%", "~!$&'()*+,;=:@", "", nil, :sym, true, [1, 2], [], { q: 1 }, Slug.new("my slug"), Slug.new(nil), Slug.new("")].each do |id|
  puts "#{id.inspect}: #{try { HELPERS.shop_path(id) }} #{try { HELPERS.shop_book_path(3, id) }} #{try { HELPERS.num_path(id) }}"
end
puts try { HELPERS.shop_path }, try { HELPERS.shop_book_path(1) }, try { HELPERS.shop_book_path(1, 2, 3) }, try { HELPERS.shop_book_path(1, 2, 3, 4) }
puts try { HELPERS.shop_path(1, format: :json) }, try { HELPERS.shop_path(1, anchor: "a b") }, try { HELPERS.shop_path(1, trailing_slash: true) }
[{ script_name: "/app" }, { trailing_slash: true }, { anchor: "z" }, { locale: "en" }, { host: "h.com" }].each do |defaults|
  ROUTES.default_url_options = defaults
  puts "#{defaults}: #{try { HELPERS.shop_path(1) }} #{try { HELPERS.root_path }} #{try { HELPERS.shop_url(1, host: "x.com") }}"
end

# an app that lives under a path (config.relative_url_root)
under = ActionDispatch::Routing::RouteSet.new(ActionDispatch::Routing::RouteSet::Config.new("/sub", false, nil))
under.draw { resources(:shops, controller: "pages") { resources :books, controller: "pages" } }
UNDER = under.url_helpers
puts UNDER.shops_path, UNDER.shop_path(1), UNDER.shop_book_path(1, "a b"), UNDER.shop_path(1, a: 2), UNDER.shop_path(1, script_name: "/own")

# defaults that aren't valid text, and a request class with a path of its own: Rails' way for both
odd = ActionDispatch::Routing::RouteSet.new
odd.draw { get("/odd", to: "pages#show", defaults: { id: "\xFF" }); get("/fine", to: "pages#show", defaults: { id: 5, kind: :x }) }
class Elsewhere < ActionDispatch::Request
  def path_info = "/b"
end
class Moved < ActionDispatch::Routing::RouteSet
  def request_class = Elsewhere
end
moved = Moved.new
moved.draw { get("/a", to: "pages#show", kind: "a"); get("/b", to: "pages#show", kind: "b") }
def answer_of(set, path)
  status, _, body = set.call(Rack::MockRequest.env_for(path))
  text = ""
  body.each { |part| text += part }
  "#{status} #{text}"
rescue => e
  e.class
end
[[odd, "/fine"], [odd, "/odd"], [moved, "/a"]].each { |set, path| 3.times { puts "#{path}: #{answer_of(set, path)}" } }
