# What an action's response is sent as: the usual ones, which take a short way, and
# those that need Rails to look at their headers. Each starts from the same empty
# response, so none may see what another changed. And what each view is made with.
require "action_controller"
require "action_view"
require "stringio"

module Rails
  class Railtie; end
end

class AForm < ActionView::Helpers::FormBuilder
  def shout(name) = "#{name.to_s.upcase}!".html_safe
end

class ThingsController < ActionController::Base
  before_action { response.headers["X-Before"] = "yes" if params[:before] }

  def page = render(html: "<p>hi</p>".html_safe)
  def text = render(plain: "hi")
  def json = render(json: { a: 1 })
  def made = render(plain: "made", status: :created)
  def nothing = head(:no_content)
  def unchanged = head(:not_modified)
  def gone = redirect_to("/elsewhere")
  def etag = (render(plain: "tagged") if stale?(etag: "v1"))
  def modified = (render(plain: "dated") if stale?(last_modified: Time.utc(2026, 1, 2)))
  def expires = (expires_in(60, public: true, must_revalidate: true); render(plain: "cached"))
  def no_store = (response.headers["Cache-Control"] = "no-store"; render(plain: "never"))
  def extras = (response.cache_control[:extras] = ["s-maxage=5"]; render(plain: "extras"))
  def typed = render(plain: "a,b", content_type: "text/csv; charset=iso-8859-1")
  def untyped = (self.response_body = "bare")
  def odd_type = (response.headers["Content-Type"] = "; charset=x"; self.response_body = "odd")
  def parts = (self.response_body = %w[a b c])
  def own_header = (response.headers["X-Own"] = "1"; render(plain: "own"))
  def bytes = send_data("bytes", filename: "a.bin")

  def committed
    render plain: "c"
    seen = [response.committed?, response.sending?, response.sent?]
    response.commit!
    seen << response.committed?
    response.headers["X-Seen"] = seen.join(",")
  end

  def view
    @a = 1
    @b = [2]
    render inline: "<%= [@a, @b, assigns.keys.sort, controller.class, request.path, action_name].inspect %>"
  end

  def assigns_given = render(inline: "<%= [@one, @two].inspect %>", assigns: { one: 1, "two" => 2 })

  def formats = render(inline: "<%= lookup_context.formats.inspect %>", formats: [:json])
  def form = render(inline: "<%= form_with(url: '/x', authenticity_token: false) { |f| f.respond_to?(:shout) ? f.shout(:a) : f.class.name } %>")
end

class FormsController < ThingsController
  default_form_builder AForm
end

ALL = %w[page text json made nothing unchanged gone etag modified expires no_store extras typed untyped odd_type parts own_header
  bytes committed view assigns_given formats form]

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  get "/forms/form", to: "forms#form"
  ALL.each { |a| get "/#{a}", to: "things##{a}" }
end

def visit(path, headers = {})
  path, query = path.split("?")
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => query.to_s, "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "SERVER_PROTOCOL" => "HTTP/1.1", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http",
    "rack.input" => StringIO.new(""), "rack.errors" => STDERR }.merge(headers)
  ROUTES.call(env)
end

def show(path, headers = {})
  status, sent, body = visit(path, headers)
  array = body.respond_to?(:to_ary)
  parts = []
  array ? parts = body.to_ary : body.each { |s| parts << s }
  body.close if body.respond_to?(:close)
  puts "#{path}: #{status} #{parts.inspect} #{array}"
  sent.except("date").sort.each { |k, v| puts "  #{k}: #{v}" }
end

puts "no default headers"
ALL.each { |a| show "/#{a}" }
show "/page?before=1"
show "/page"
show "/forms/form"

puts "conditional"
tag = visit("/etag")[1]["ETag"]
show "/etag", "HTTP_IF_NONE_MATCH" => tag
show "/etag", "HTTP_IF_NONE_MATCH" => %(W/"other" , #{tag})
show "/etag", "HTTP_IF_NONE_MATCH" => %(W/"other")
show "/modified", "HTTP_IF_MODIFIED_SINCE" => Time.utc(2026, 1, 2).httpdate

puts "default headers"
ActionDispatch::Response.default_headers = { "X-Frame-Options" => "SAMEORIGIN", "X-Two" => "2" }
%w[page own_header page nothing].each { |a| show "/#{a}" }
ActionDispatch::Response.default_headers = { "X-Two" => "changed", "Cache-Control" => "no-cache" }
%w[page expires page].each { |a| show "/#{a}" }
ActionDispatch::Response.default_headers = nil
show "/page"

# a middleware reads and writes the headers of what came back, by any case
headers = visit("/own_header")[1]
headers["X-Later"] = "2"
puts headers.class, headers["X-OWN"], headers["Content-type"], headers["x-later"], headers.key?("X-Later")

# the body, as middleware asks it
body = visit("/page")[2]
p body.respond_to?(:to_ary), body.respond_to?(:to_path), body.respond_to?(:each), body.respond_to?(:call), body.respond_to?(:close), body.respond_to?(:nope)
all = []
body.each { |s| all << s }
p all

r = ActionDispatch::Response.create(404, { "X-A" => "1" }, ["no"])
p r.status, r.headers.to_a, r.body, r.committed?, r.to_a[0], r.committed?, r.message
one = ActionDispatch::Response.create
two = ActionDispatch::Response.create
one.headers["X-One"] = "1"
one.body = "one"
one.cache_control[:public] = true
p two.headers.to_a, two.body, two.cache_control, one.body
