# `render plain:` and `body:` make no view (shims/patches/action_view/rendering), and what a
# render asks first is answered in one pass (action_controller/metal/rendering, renderers,
# action_dispatch/http/request and response): the same body, headers, events and formats as
# in Rails, and Rails' own way for a controller with methods of its own.
require "action_controller"
require "action_view"
require "active_support/core_ext/string/output_safety"
require "stringio"

class Texty
  def to_text = "from to_text"
  def to_s = "from to_s"
end
class TextsController < ActionController::Base
  def self.shows(name, &block) = define_method(name, &block)

  def plain = render(plain: "ok <b>")
  def body = render(body: "raw")
  def both = render(plain: "plain", body: "body")
  def none = render(plain: nil)
  def number = render(plain: 12)
  def symbol = render(plain: :sym)
  def object = render(plain: Texty.new)
  def safe = render(plain: "<i>".html_safe)
  def html = render(html: "<i>")
  def html_safe = render(html: "<i>".html_safe)
  def created = render(plain: "made", status: :created, location: "/made/1")
  def typed = render(plain: "a,b", content_type: "text/csv")
  def typed_before
    self.content_type = "application/x-own"
    render plain: "own"
  end
  def charset_only
    response.charset = "utf-16"
    render plain: "c"
  end
  def layout = render(plain: "in", layout: "frame")
  def inline = render(inline: "<%= 1 + 1 %> <%= @seen %>")
  def json = render(json: { a: 1 })
  def twice
    render plain: "1"
    render plain: "2"
  end
  def string_first
    s = render_to_string(plain: "first")
    before = [rendered_format.to_s, lookup_context.formats.first(3), formats.size, response.media_type]
    render plain: [s, before].inspect
  end
  def after
    render plain: "x"
    self.response_body = [rendered_format.to_s, rendered_format.class, lookup_context.formats.first(3), lookup_context.html_fallback_for_js].inspect
  end
  def js_formats
    self.formats = [:js]
    s = render_to_string(plain: "js")
    render plain: [s, lookup_context.formats, lookup_context.html_fallback_for_js].inspect
  end
  def variant
    request.variant = :phone
    render plain: request.variant.phone?.inspect
  end
  def with_locals = render(plain: "l", locals: { a: 1 }, formats: [:json])
  def template_too = render("missing_template", plain: "t")
  def vary_star
    response.headers["Vary"] = "*"
    render plain: "v"
  end
  def vary_own
    response.headers["Vary"] = "Accept, Cookie"
    render plain: "v"
  end
  def no_body = head(:no_content)
  def csv = render(csv: [1, 2])
  def upper = render(upper: "shout")
end
ActionController::Renderers.add(:csv) do |rows, _options|
  self.content_type = Mime[:csv]
  rows.join(",")
end

module Counted
  def view_context
    (@contexts ||= []) << :made
    super
  end
end
class CountedController < ActionController::Base
  include Counted
  def show
    s = render_to_string(plain: "x")
    render plain: [s, @contexts].inspect
  end
end
class OwnTemplateController < ActionController::Base
  def show = render(plain: "mine")
  private def _render_template(options) = "<#{super}>"
end
class BelowController < OwnTemplateController; end
class PrefixedController < ActionController::Base
  def show = render(plain: [lookup_context.prefixes, _prefixes].inspect)
  def _prefixes = super + ["shared"]
end
class ChildController < TextsController
  prepend_view_path "/nowhere"
  def show = render(plain: [lookup_context.prefixes, view_paths.map(&:to_s)].inspect)
end
class UpperController < TextsController
  ActionController::Renderers.add(:upper) { |s, _| s.upcase }
  def plain = render(plain: "child")
end
class SmallController < ActionController::API
  def show = render(plain: "api")
  def json = render(json: [1])
end
TEXTS = %w[plain body both none number symbol object safe html html_safe created typed typed_before charset_only layout inline json twice
  string_first after js_formats variant with_locals template_too vary_star vary_own no_body csv upper]
OTHERS = %w[/upper/plain /upper/upper /small/show /small/json /counted /own_template /below /prefixed /child]
ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  TEXTS.each { |a| get "/texts/#{a}(.:format)", to: "texts##{a}" }
  %w[upper#plain upper#upper small#show small#json].each { |to| get "/#{to.tr("#", "/")}", to: to }
  %w[counted own_template below prefixed child].each { |c| get "/#{c}", to: "#{c}#show" }
end
def visit(path, more = {})
  path, query = path.split("?")
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => query || "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test",
    "SERVER_NAME" => "x.test", "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") }.merge(more)
  status, headers, body = ROUTES.call(env)
  text = +""
  body.each { |x| text << x }
  p [path, status, headers.slice("content-type", "vary", "location").to_a, text]
rescue => e
  p [path, e.class, e.message.lines.first.chomp]
end
module Heard
  @events = []
  class << self
    attr_reader :events
    def add(payload) = @events += [payload]
  end
end
def all
  TEXTS.each { |a| visit "/texts/#{a}" }
  OTHERS.each { |path| visit path }
end
all
seen = ActiveSupport::Notifications.subscribe("render_template.action_view") { |event| Heard.add(event.payload) }
all
p Heard.events.size, Heard.events.uniq
ActiveSupport::Notifications.unsubscribe(seen)
raises = ActiveSupport::Notifications.subscribe("render_template.action_view") { |*| raise ArgumentError, "from the subscriber" }
visit "/texts/plain"
ActiveSupport::Notifications.unsubscribe(raises)

XHR = { "HTTP_X_REQUESTED_WITH" => "XMLHttpRequest" }
BROWSER = { "HTTP_ACCEPT" => "text/html,application/xhtml+xml,*/*;q=0.8" }
JSON_ = { "HTTP_ACCEPT" => "application/json" }
["/texts/plain", "/texts/plain.json", "/texts/plain?format=xml", "/texts/plain?format=", "/texts/plain?format=nope", "/texts/after"].each do |path|
  [{}, XHR, BROWSER, JSON_, { "HTTP_ACCEPT" => "" }, XHR.merge(JSON_)].each { |more| visit path, more }
end
ActionDispatch::Request.ignore_accept_header = true
visit "/texts/plain", JSON_
visit "/texts/plain", XHR
ActionDispatch::Request.ignore_accept_header = false
ActionDispatch::Request.strict_accept_header = true
visit "/texts/after", BROWSER
ActionDispatch::Request.strict_accept_header = false
