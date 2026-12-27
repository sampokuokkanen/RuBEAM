# ActionDispatch::Response#content_type=, whose header is kept by type and charset
require "action_controller"

R = ActionDispatch::Response
def show(r) = p([r.get_header("content-type"), r.media_type, r.charset, r.content_type])
def set(*types)
  r = R.new
  types.each { |t| r.content_type = t }
  r
end

2.times do
  show set("text/html")
  show set("application/json")
  show set(:json)
  show set(Mime[:html])
  show set("text/html; charset=iso-8859-1")
  show set("text/csv;header=present")
  show set("made/up")
  show set("")
  show set(nil)
  show set("text/html", "text/plain")
  show set("text/html; charset=EUC-JP", "text/plain")
end

r = R.new
r.charset = "shift_jis"
r.content_type = "text/html"
show r

# the same type under another default
was = R.default_charset
R.default_charset = "utf-16"
show set("text/html")
R.default_charset = was
show set("text/html")

# changed after it was set
r = set("text/html")
r.charset = "utf-16"
show r
r.set_header("content-type", "image/png")
show r
show set("text/html")

class PagesController < ActionController::Base
  def html = render(html: "<p>".html_safe)
  def plain = render(plain: "a")
  def json = render(json: { a: 1 })
  def typed = render(plain: "a", content_type: "text/csv")
  def body = render(body: "a")
end
env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "h", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") }
2.times do
  %i[html plain json typed body].each do |a|
    status, headers, = PagesController.action(a).call(env.dup)
    p [a, status, headers["content-type"]]
  end
end
