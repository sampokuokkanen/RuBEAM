# What a request sets up before the action runs: its path parameters and the
# controller they name, a response with the default headers, its body and
# Cache-Control, the view's details (shims/patches: action_dispatch/http/request,
# http/response, action_view/lookup_context).
require "action_controller"
require "action_view"
require "stringio"

# (as the railtie sets them)
ActionDispatch::Response.default_headers = {
  "X-Frame-Options" => "SAMEORIGIN", "X-XSS-Protection" => "0", "X-Content-Type-Options" => "nosniff",
  "X-Permitted-Cross-Domain-Policies" => "none", "Referrer-Policy" => "strict-origin-when-cross-origin"
}

class SetupController < ActionController::Base
  skip_parameter_encoding :raw
  def show = render(plain: [params[:id], params[:id].encoding, request.path_parameters, request.controller_class].inspect)
  def raw = render(plain: [params[:id].bytes, params[:id].bytesize].inspect)

  def change
    response.headers["X-Frame-Options"] = "DENY"
    response.headers.delete("x-content-type-options")
    response.headers["x-new"] = "1"
    head :no_content
  end

  def cached
    expires_in 60, public: true
    render plain: "c"
  end
end
class OtherController < ActionController::Base
  def show = render(plain: "other")
end

def request(path = nil, klass = ActionDispatch::Request)
  r = klass.new("REQUEST_METHOD" => "GET", "PATH_INFO" => "/", "QUERY_STRING" => "", "HTTP_HOST" => "x.test", "SERVER_NAME" => "x.test",
    "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new(""))
  r.path_parameters = path if path
  r
end
def call(controller, action, more = {})
  res = controller.make_response!(r = request({ controller: controller.controller_path, action: action.to_s, **more }))
  status, headers, body = controller.new.dispatch(action, r, res)
  parts = []
  body.each { |x| parts << x }
  p [status, headers.to_h.except("date").sort, parts.join]
end

# each twice: the second finds what the first kept
2.times do
  call SetupController, :show, id: "é"
  call SetupController, :raw, id: "é"
  call SetupController, :change
  call OtherController, :show
  call SetupController, :cached
end

# again on one request: what was made of the last ones goes
r = request({ controller: "setup", action: "show", id: "1" })
p r.parameters, r.controller_class
r.path_parameters = { controller: "other", action: "show", id: "2" }
p r.parameters, r.controller_class, r.path_parameters
r.path_parameters = { controller: "missing", id: "3" }
p r.parameters, r.path_parameters, r.has_header?("action_dispatch.request.controller_class")
begin
  r.controller_class
rescue ActionDispatch::MissingController => e
  p e.class
end
r.path_parameters = { id: "4" }
p r.parameters
begin
  r.path_parameters = { controller: "setup", action: "show", id: "\xFF" }
rescue ActionController::BadRequest => e
  p e.message
end
begin
  r.path_parameters = { controller: "set\xFF", action: "show" }
rescue ActionController::BadRequest => e
  p e.message
end

# a request class that finds its controllers its own way
class OtherRequest < ActionDispatch::Request
  def controller_class_for(name) = OtherController
end
2.times { p request({ controller: "setup", action: "show" }, OtherRequest).controller_class, request({ controller: "setup", action: "show" }).controller_class }

R = ActionDispatch::Response
p R.create.headers.to_h, R.create.headers.class, R.create(404, { "X-A" => "1", "x-frame-options" => "no" }, ["b"]).to_a.first(2).map { |x| x.respond_to?(:to_h) ? x.to_h.sort : x }
p R.create(200, {}, [], default_headers: { "Cache-Control" => "public, max-age=5, foo=1", "X-Z" => "z" }).then { |x| [x.headers.to_h, x.cache_control] }
p R.create.then { |x| [x.headers.to_h.size, x.cache_control] }
was = R.default_headers
R.default_headers = { "x-only" => "this" }
p R.create.headers.to_h
R.default_headers = nil
p R.create.headers.to_h
R.default_headers = was
p R.create.headers.to_h.size, R.create.headers["X-FRAME-OPTIONS"]

[["a", "b"], [], "text", nil].each do |b|
  x = R.create
  x.body = b
  p x.body
end
class Streamed
  def each = yield("s1") && yield("s2")
end
x = R.create
x.body = Streamed.new
p x.stream.class

# the details that contexts start with are each one's own
c = ActionView::LookupContext.new([])
d = ActionView::LookupContext.new([])
c.formats = [:html]
c.variants = [:phone]
p c.formats, c.variants, d.formats.size > 10, d.variants, d.locale, ActionView::LookupContext.new([], formats: [:json]).formats
