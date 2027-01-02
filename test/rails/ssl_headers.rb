# ActionDispatch::SSL: where plain requests are sent, and the headers that secure ones get
require "action_controller"
require "action_dispatch"

APP = ->(env) { [200, { "content-type" => "text/plain", "set-cookie" => env["test.cookies"] }.compact, ["ok"]] }
def ask(app, url, method: "GET", cookies: nil, **env)
  status, headers, body = app.call(Rack::MockRequest.env_for(url, "REQUEST_METHOD" => method, "test.cookies" => cookies, **env))
  puts "#{status} #{headers.to_a.sort.inspect} #{body.to_a.inspect}"
end

ssl = ActionDispatch::SSL.new(APP)
ask(ssl, "http://example.org/a?b=c")
ask(ssl, "http://example.org:8080/a", method: "POST")
ask(ssl, "https://example.org/")
ask(ssl, "http://example.org/", "HTTP_X_FORWARDED_PROTO" => "https")
ask(ssl, "https://example.org/", cookies: ["a=1; path=/", "b=2; path=/; secure", "c=3; SECURE; path=/", "secure=4"])
ask(ssl, "https://example.org/", cookies: "one=1; path=/")
ask(ActionDispatch::SSL.new(APP, hsts: { expires: 500, subdomains: false, preload: true }), "https://example.org/")
ask(ActionDispatch::SSL.new(APP, hsts: false), "https://example.org/", cookies: ["a=1"])
ask(ActionDispatch::SSL.new(APP, secure_cookies: false), "https://example.org/", cookies: ["a=1"])
ask(ActionDispatch::SSL.new(APP, redirect: { exclude: ->(request) { request.path == "/up" } }), "http://example.org/up")
ask(ActionDispatch::SSL.new(APP, redirect: { host: "safe.example", port: 444, status: 308 }), "http://example.org/x")
ask(ActionDispatch::SSL.new(APP, ssl_default_redirect_status: 308), "http://example.org/x", method: "PUT")
own = ActionDispatch::SSL.new(->(env) { [200, { "strict-transport-security" => "max-age=1" }, []] })
ask(own, "https://example.org/")
