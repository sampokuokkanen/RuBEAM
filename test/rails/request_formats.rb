# The format, the Vary header and what a view is given, for each kind of request.
require "action_controller"
require "action_dispatch"
require "action_view"
require "stringio"

class PagesController < ActionController::Base
  def show
    @title = "t"
    @_mine = "kept"
    fs = request.formats.map { |f| f.to_s }
    @seen = fs
    render plain: "#{fs.inspect} #{request.format.to_s.inspect} #{request.format.symbol.inspect} #{view_assigns.sort_by { |k, _| k }.inspect}"
  end

  def vary
    response.headers["Vary"] = "Cookie"
    render plain: "ok"
  end

  def blank
    response.headers["Vary"] = ""
    render plain: "ok"
  end

  def switched
    request.format = :json
    render plain: [request.formats.map(&:to_s), request.format.symbol, request.parameters[:format], request.params["format"]].inspect
  end

  def several
    request.formats = [:xml, :html]
    render plain: [request.formats.map(&:to_s), request.parameters[:format]].inspect
  end
end

class OwnController < ActionController::Base
  def show
    @a = 1
    @b = nil
    render plain: view_assigns.sort_by { |k, _| k }.inspect
  end

  private
    def _protected_ivars = super + [:@a]
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/show(.:format)", to: "pages#show"
  get "/file/*rest", to: "pages#show", format: false
  get "/vary(.:format)", to: "pages#vary"
  get "/blank", to: "pages#blank"
  get "/switched", to: "pages#switched"
  get "/several", to: "pages#several"
  get "/own", to: "own#show"
end

def visit(path, headers = {})
  path, query = path.split("?")
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => query.to_s, "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
          "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
          "rack.input" => StringIO.new(""), "rack.errors" => STDERR }.merge(headers)
  status, h, body = ROUTES.call(env)
  text = +""
  body.each { |x| text << x }
  puts "#{path} #{query.inspect} #{headers.inspect}", "  #{status} #{h["content-type"].inspect} vary=#{h["vary"].inspect}", "  #{text.lines.first}"
rescue => e
  puts "#{path} #{query.inspect} #{headers.inspect}", "  #{e.class}: #{e.message.lines.first}"
end

BROWSER = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
XHR = { "HTTP_X_REQUESTED_WITH" => "XMLHttpRequest" }
accepts = [nil, "", " ", "*/*", BROWSER, "application/json", "text/html", "application/json, text/html;q=0.5", "nonsense/type", "a"]

def all(accepts)
  accepts.each do |a|
    h = a.nil? ? {} : { "HTTP_ACCEPT" => a }
    visit "/show", h
    visit "/show", h.merge(XHR)
  end
end
all(accepts)
["/show.json", "/show.html", "/show.nope", "/show?format=xml", "/show?format=", "/file/a.json", "/file/a.b/c", "/file/a"].each do |path|
  visit path
  visit path, "HTTP_ACCEPT" => BROWSER
end
visit "/show", "HTTP_X_REQUESTED_WITH" => "other"
visit "/show", "CONTENT_TYPE" => "application/json"
visit "/show", "action_dispatch.original_path" => "/show.json"
visit "/vary"
visit "/vary.json"
visit "/blank"
visit "/switched"
visit "/several"
visit "/own"

puts "== strict"
ActionDispatch::Http::MimeNegotiation.strict_accept_header = true
all(accepts.first(6))
ActionDispatch::Http::MimeNegotiation.strict_accept_header = false
puts "== ignored"
ActionDispatch::Request.ignore_accept_header = true
all(accepts.first(6))
