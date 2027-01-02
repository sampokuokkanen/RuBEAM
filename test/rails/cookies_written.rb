# ActionDispatch::Cookies writing what the application set into the response: onto headers of each kind, for each kind of body
require "action_controller"
require "action_dispatch/middleware/cookies"

def response(status: 200, headers: {}, body: "page")
  r = ActionDispatch::Response.new(status, headers)
  r.body = body
  r.to_a
end
SET = {
  one: ->(jar) { jar[:a] = "1 & 2" },
  three: ->(jar) { jar[:a] = "1"; jar[:b] = { value: %w[x y], path: "/b", httponly: true }; jar["c"] = { value: "3", same_site: :none, expires: Time.utc(2030, 1, 2) } },
  secure: ->(jar) { jar[:a] = { value: "1", secure: true }; jar[:b] = "2" },
  only_secure: ->(jar) { jar[:a] = { value: "1", secure: true } },
  deleted: ->(jar) { jar[:a] = "1"; jar.delete(:old) },
  none: ->(jar) { jar[:old] },
  same: ->(jar) { jar[:old] = "here" },
}
ANSWERS = {
  page: -> { response },
  with_cookie: -> { response(headers: { "Set-Cookie" => "z=1", "X-Own" => "y" }) },
  with_two: -> { response(headers: { "Set-Cookie" => ["z=1", "y=2"] }) },
  no_content: -> { response(status: 204, body: "") },
  not_modified: -> { response(status: 304) },
  proxied: -> { s, h, b = response; [s, h, Rack::BodyProxy.new(b) { puts "closed" }] },
  proxied_204: -> { s, h, b = response(headers: { "Content-Type" => "text/x" }); [204, h, Rack::BodyProxy.new(b) { puts "closed" }] },
  listed: -> { s, h, b = response(headers: { "ETag" => "x" }); [s, h, b.to_ary] },
  listed_204: -> { s, h, = response(status: 204); [s, h, ["x"]] },
  empty: -> { s, h, = response; [s, h, []] },
  plain: -> { [200, { "X-Plain" => "1" }, ["a", "b"]] },
  text_status: -> { s, h, b = response; [s.to_s, h, b] },
}
def show(app, **env)
  request = { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http", "HTTP_COOKIE" => "old=here" }
  status, headers, body = app.call(request.merge(env.transform_keys(&:to_s)))
  text = +""
  body.each { |part| text << part }
  body.close if body.respond_to?(:close)
  "#{status.inspect} #{headers.to_a.sort.inspect} #{text}"
rescue => e
  "#{e.class}: #{e.message}"
end
SET.each do |name, set|
  ANSWERS.each do |kind, answer|
    # (with nothing to write, a response that isn't Rails' own is left as it is: docs/rails.md)
    next if %i[none same].include?(name) && %i[proxied_204 listed_204 plain text_status].include?(kind)
    app = ActionDispatch::Cookies.new(->(env) { set.call(ActionDispatch::Request.new(env).cookie_jar); answer.call })
    puts "#{name}, #{kind}: #{show(app)}"
  end
end
app = ActionDispatch::Cookies.new(->(env) { SET[:secure].call(ActionDispatch::Request.new(env).cookie_jar); response })
puts show(app, "rack.url_scheme": "https", HTTPS: "on")
puts show(ActionDispatch::Cookies.new(->(env) { ActionDispatch::Request.new(env).cookie_jar["a;b"] = "1"; response }))
