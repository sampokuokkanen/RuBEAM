require "action_dispatch"
require "action_controller/metal/strong_parameters"

module Rails
  class Railtie; end
end

class Blog
  def self.call(env) = [200, {}, ["blog script=#{env["SCRIPT_NAME"]} path=#{env["PATH_INFO"]}"]]
end

class OnlyTablets
  def self.matches?(request) = request.user_agent.to_s.include?("Tablet")
end

echo = ->(env) { [200, {}, ["#{env["action_dispatch.request.path_parameters"].inspect}"]] }

routes = ActionDispatch::Routing::RouteSet.new
routes.draw do
  root "home#index"

  concern :commentable do
    resources :comments, only: [:index, :create]
  end

  resources :users do
    member { get :avatar; post :ban }
    collection { get :search }
    resources :posts, shallow: true, concerns: :commentable
    get :stats, on: :member
  end
  resource :session, only: [:new, :create, :destroy]
  resources :photos, param: :slug, path: "pics", except: [:destroy], constraints: { slug: /[a-z-]+/ }
  resources :tags, :labels, only: :show

  namespace :admin do
    root to: "dashboard#show"
    resources :users, only: %i[index show]
    namespace(:reports, path: "r") { get "daily/:year-:month", action: :daily, controller: "sales", year: /\d{4}/ }
  end

  scope "(:locale)", locale: /en|fi/ do
    get "about" => "pages#about", as: :about
  end
  scope module: "api", path: "api", as: "api", defaults: { format: :json } do
    resources :things, only: [:index, :show]
  end
  scope path_names: { new: "uusi", edit: "muokkaa" } do
    resources :cars, only: [:new, :edit]
  end

  get "/tablet", to: echo, constraints: OnlyTablets
  get "/tablet", to: ->(env) { [200, {}, ["desktop"]] }
  get "/sub", to: echo, constraints: { subdomain: "api" }, as: :sub
  get "/pass/:x", to: ->(env) { [404, { "x-cascade" => "pass" }, []] }
  get "/pass/*rest", to: echo, format: false
  match "/both", to: echo, via: [:get, :post], as: :both
  match "/any", to: echo, via: :all
  get "/v:major.:minor/:file.txt", to: echo
  get "/opt(/:a(/:b))", to: echo, as: :opt
  get "/lam", to: echo, constraints: ->(req) { req.params["ok"] == "1" }
  get "/old/:id", to: redirect("/users/%{id}")
  get "/older", to: redirect { |params, req| "/new?from=#{req.path}" }, status: 302
  mount Blog, at: "/blog"
  mount Blog => "/other", as: :other_blog

  direct(:homepage) { "https://example.org/home" }
  direct(:cdn, host: "cdn.example.org") { |file, options| "https://#{options[:host]}/#{file}" }
end

routes.routes.each do |r|
  puts "#{r.name.inspect} #{r.verb} #{r.path.spec} #{r.defaults.inspect} #{r.path.requirements.inspect}"
end

def hit(routes, verb, path, env = {})
  env = Rack::MockRequest.env_for(path, env.merge(method: verb))
  req = ActionDispatch::Request.new(env)
  found = []
  routes.router.recognize(req) { |r, params| found << [r.path.spec.to_s, params] }
  puts "#{verb} #{path} #{found.inspect}"
end

%w(/ /users /users/new /users/7 /users/7.xml /users/7/edit /users/7/avatar /users/search /users/7/stats /users/7/posts /posts/3 /posts/3/comments
   /session/new /pics/blue-sky /pics/Blue /pics/blue-sky/edit /tags/4 /labels/4 /admin /admin/users /admin/users/2 /admin/r/daily/2026-12
   /admin/r/daily/26-12 /about /en/about /fi/about /sv/about /api/things /api/things/1.xml /cars/uusi /cars/1/muokkaa /both /any /v1.2/read.txt
   /v1/read.txt /opt /opt/1 /opt/1/2 /opt/1/2/3 /opt/1.json /blog /blog/a/b.c /blogger /blog.rss /other/ /users/7/ /users//7 /users/a.b.c /users/%2F /users/%C3%A4).each { |path| hit(routes, "GET", path) }
%w(/users /session /both /any /users/7/ban /users/7).each { |path| hit(routes, "POST", path) }
hit(routes, "PATCH", "/users/7")
hit(routes, "PUT", "/users/7")
hit(routes, "DELETE", "/users/7")
hit(routes, "DELETE", "/session")
hit(routes, "HEAD", "/users/7")
hit(routes, "OPTIONS", "/any")

def call(routes, path, env = {})
  status, headers, body = routes.call(Rack::MockRequest.env_for(path, env))
  puts "#{path} -> #{status} #{headers["location"] || headers["Location"]} #{body.each.to_a.join}"
end
call(routes, "/tablet")
call(routes, "/tablet", "HTTP_USER_AGENT" => "A Tablet")
call(routes, "http://api.example.org/sub")
call(routes, "http://www.example.org/sub")
call(routes, "/pass/a")
call(routes, "/pass/a/b.c")
call(routes, "/lam?ok=1")
call(routes, "/lam")
call(routes, "/old/5")
call(routes, "/older")
call(routes, "/blog/x/y")
call(routes, "/other")
call(routes, "/nothing")

h = routes.url_helpers
p h.users_path, h.user_path(5), h.edit_user_path(id: 5), h.user_posts_path(5, page: 2), h.post_path(1), h.post_comments_path(1, anchor: "c")
p h.avatar_user_path(1), h.search_users_path(q: "a b"), h.new_session_path, h.photo_path("sky"), h.admin_root_path, h.admin_user_path(3)
p h.about_path, h.about_path(locale: "fi"), h.api_thing_path(4), h.new_car_path, h.opt_path, h.opt_path(1), h.opt_path(1, 2), h.root_path, h.root_url(host: "x.org", protocol: "https")
p h.homepage_url, h.homepage_path, h.cdn_url("a.js"), h.both_path(format: "xml"), h.user_url(1, host: "h.org", port: 3000, trailing_slash: true)
begin
  h.user_path
rescue => e
  puts "#{e.class}: #{e.message}"
end
begin
  h.photo_path("UPPER")
rescue => e
  puts "#{e.class}: #{e.message}"
end
begin
  h.nope_path
rescue NoMethodError => e
  puts e.class
end
p h.respond_to?(:users_path), h.respond_to?(:nope_path)
p routes.generate_extras({ controller: "users", action: "show", id: 3, x: 1 })
p routes.url_for(controller: "admin/users", action: "index", only_path: true, host: "q.org")
begin
  routes.draw { get "/x/:controller", to: "a#b" }
rescue ArgumentError => e
  puts e.message
end
begin
  routes.draw { resources :a, only: [:bogus] }
rescue ArgumentError => e
  puts e.message
end
