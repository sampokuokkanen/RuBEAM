# The parameters that go to the log, filtered; a request's parameters when it has only
# its path's; which paths count as normalized; a controller with middleware (shims/patches:
# active_support/parameter_filter, action_dispatch/http/request and filter_parameters,
# journey/router/utils, action_controller/metal; RuBEAM.Native.Params).
require "action_controller"
require "action_dispatch/http/filter_parameters"
require "stringio"

PF = ActiveSupport::ParameterFilter
HWIA = ActiveSupport::HashWithIndifferentAccess
class Upload
  def initialize(name) = @name = name
  def inspect = "#<Upload #{@name}>"
end
LIST = [:passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc]

PARAMS = {
  controller: "posts", "action" => "show", id: 3, Password: "x", "user_password_again" => "y", "EMAIL" => nil, "e-mail" => 1,
  api_key: ["a"], key: 1.5, "to" => "t", "toke" => true, "xtoken" => :s, "ssssn" => 1, "ssn" => { a: 1 },
  user: { name: "é", otp: 1, list: [1, "two", { token: 1, deep: [[{ salt: 2, "ok" => nil }]] }] },
  file: Upload.new("a"), empty: {}, none: [], "" => "blank", "clé" => 1, "clé_secret" => 2, "ſſn" => 3, "to\u212Aen" => 4
}
# (one name that isn't ASCII sends the whole hash to Rails' own filter: without them, it's filtered natively)
ASCII = PARAMS.reject { |k, _| !k.to_s.ascii_only? }
FILTERS = {
  list: LIST, strings: ["PASSW", "Token"], precompiled: PF.precompile_filters(LIST), one: [:id], none: [],
  regexps: [/^pass/, /token\z/i, :email], mixed: PF.precompile_filters([:passw, /to/, "salt"]),
  prefix: [:pass, :password, :passw], odd: ["e-mail", "a.b"], dotted: ["user.otp", /user\.name/], exact: [/\Aid\z/, /^key$/, :salt],
  procs: [:email, ->(k, v) { v.upcase! if k == "never" }], symbol_and_empty: ["", :zzz]
}
FILTERS.each do |name, filters|
  f = PF.new(filters)
  p name, f.filter(PARAMS), f.filter(HWIA.new(PARAMS)), f.filter(ASCII), f.filter(HWIA.new(ASCII))
  p [f.filter_param("password", 1), f.filter_param("id", 2)]
end
# (lists that are == and not eql?)
[[1.0], [1], [1.0]].each { |l| p ActionDispatch::Http::FilterParameters.parameter_filter_for(l).filter({ "pin1" => 1, "pin1.0" => 2 }) }
p PF.new(LIST, mask: "*").filter({ a: 1, otp: 2 }), PF.new(LIST, mask: nil).filter({ a: 1, otp: 2 }), PF.new([:a], mask: :gone).filter({ a: 1 })
big = (1..40).to_h { |i| ["k#{i}", i] }.merge("k_token" => 1)
p PF.new(LIST).filter(big), PF.new(LIST).filter(HWIA.new(big)).class
p PF.new(LIST).filter({ 1 => 2, nil => 3 })
d = Hash.new(7).merge(otp: 1)
p PF.new(LIST).filter(d), PF.new(LIST).filter(d)[:nope]
i = HWIA.new(otp: 1, a: 1)
i.default = 5
j = PF.new(LIST).filter(i)
p j, j[:nope], j[:a], j["a"], i
j[:b] = { c: 1 }
p j[:b][:c], j.class, i.key?(:b)
class Sub < HWIA; end
p PF.new(LIST).filter(Sub.new(otp: 1)).class

def request(query = "", path = {}, more = {})
  r = ActionDispatch::Request.new({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/", "QUERY_STRING" => query, "HTTP_HOST" => "x.test", "SERVER_NAME" => "x.test",
    "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") }.merge(more))
  r.path_parameters = path
  r
end
form = { "REQUEST_METHOD" => "POST", "CONTENT_TYPE" => "application/x-www-form-urlencoded", "CONTENT_LENGTH" => "14", "rack.input" => StringIO.new("a=1&password=2") }
[LIST, [], PF.precompile_filters(LIST), [:id]].each do |filters|
  2.times do
    [request, request("", { id: "3", token: "t" }), request("email=a&b=1", { id: "3" }), request("", { id: "1", "id" => "2", x: { y: 1 }, z: [1, { w: 2 }] }),
     request("", { id: "3" }, form.merge("rack.input" => StringIO.new("a=1&password=2")))].each do |r|
      r.set_header("action_dispatch.parameter_filter", filters)
      p r.parameters, r.filtered_parameters, r.filtered_path, r.request_parameters, r.query_parameters
      p [r.params[:id], r.params["id"], r.params.class, r.request_parameters.class, r.query_parameters.class]
    end
  end
end
r = request("", { id: "3" })
r.request_parameters.merge(mine: 1)
p r.params, r.request_parameters, r.env.keys.grep(/dispatch\.request\./).sort
r.path_parameters = { id: "4", controller: "posts" }
p r.params, r.path_parameters
r = request("", { id: "3" }, "REQUEST_METHOD" => "HEAD")
p r.params, r.head?
p request("", { id: "3" }).tap { |x| x.set_header("action_dispatch.request.query_parameters", { "q" => 1 }) }.params
p request("", { id: "3" }).tap { |x| x.request_parameters = { "q" => 1 } }.params

U = ActionDispatch::Journey::Router::Utils
["/", "", nil, "/a", "/a/", "a", "a/", "//", "/a//b", "/a/b", "/%20", "/a%", "/é", "/é/", "/é//b", "/a b", "/.", "///"].each { |x| p [x, U.normalized_path?(x)] }
p U.normalize_path("/a//b/"), U.normalize_path("x%2f"), U.normalize_path("/é/")

class Stamp
  def initialize(app, word) = (@app = app; @word = word)
  def call(env)
    status, headers, body = @app.call(env)
    [status, headers.merge("x-stamp" => @word), body]
  end
end
class PlainController < ActionController::Base
  def show = render(plain: [params.to_unsafe_h, request.filtered_parameters, request.path_parameters].inspect)
  def pass = (response.headers["x-cascade"] = "pass"; head(:not_found))
  def last = render(plain: "last #{params[:id]} #{params.key?(:first)}")
end
class StampedController < PlainController
  use Stamp, "in"
end
class BelowController < StampedController; end
ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/plain/:id", to: "plain#show"
  get "/stamped/:id", to: "stamped#show"
  get "/below/:token", to: "below#show"
  get "/pass/:first", to: "plain#pass", id: "a"
  get "/pass/:id", to: "plain#last"
  get "/gone/:id", to: "missing#show"
end
def visit(path, more = {})
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test", "SERVER_NAME" => "x.test",
    "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new(""), "action_dispatch.parameter_filter" => LIST }.merge(more)
  status, headers, body = ROUTES.call(env)
  text = +""
  body.each { |x| text << x }
  p [path, status, headers["x-stamp"], text]
rescue => e
  p [path, e.class, e.message]
end
2.times do
  visit "/plain/1"
  visit "/plain//1/"
  visit "/plain/%C3%A9"
  visit "/stamped/2"
  visit "/below/3"
  visit "/pass/4"
  visit "/gone/5"
  visit "/plain/6", (1..30).to_h { |n| ["HTTP_X_#{n}", n.to_s] }
  visit "/plain/7", "action_dispatch.request.path_parameters" => { outer: "o", id: "0" }
end
