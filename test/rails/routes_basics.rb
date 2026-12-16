require "action_dispatch"
require "action_controller/metal/strong_parameters"

def app(name) = ->(env) { [200, {}, ["#{name} #{env["action_dispatch.request.path_parameters"].inspect}"]] }

routes = ActionDispatch::Routing::RouteSet.new
routes.draw do
  root to: app("root")
  get "/about", to: app("about"), as: :about
  get "/users/:id", to: app("user"), as: :user
  post "/users", to: app("create")
  get "/files/*path", to: app("files"), as: :files
  get "/n/:id", to: app("number"), constraints: { id: /\d+/ }
  get "/n/:id", to: app("word")
  get "(/:locale)/help", to: app("help"), as: :help
  scope "/admin" do
    delete "/things/:thing_id", to: app("thing"), as: :thing
  end
end

def hit(routes, verb, path)
  env = Rack::MockRequest.env_for(path, method: verb)
  status, headers, body = routes.call(env)
  puts "#{verb} #{path} -> #{status} #{body.each.to_a.join}"
end

[%w(GET /), %w(GET /about), %w(GET /about.json), %w(GET /users/1), %w(GET /users/a.b), %w(GET /users/1.json),
 %w(GET /users/a%20b), %w(POST /users), %w(PUT /users), %w(GET /users), %w(GET /files/a/b/c.txt), %w(GET /n/12), %w(GET /n/ab),
 %w(GET /help), %w(GET /fi/help), %w(DELETE /admin/things/7), %w(GET /nope), %w(HEAD /about), %w(GET /users/1/)].each { |v, p| hit(routes, v, p) }


h = routes.url_helpers
p h.user_path(3), h.user_path(3, format: :json), h.about_path(a: 1), h.help_path, h.help_path(locale: "fi"), h.thing_path(9), h.files_path("a/b")
p h.user_url(3, host: "example.com")
