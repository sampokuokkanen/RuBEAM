# The paths a page writes, by what its controller's default_url_options and the request's own parameters are
require_relative "helpers_app/config/application"
Rails.application.initialize!
Rails.application.routes.draw do
  root "pages#home"
  get "about", to: "pages#about"
  resources :shops do
    resources :reviews, only: [:show, :index]
  end
  scope ":locale" do
    resources :guides, only: [:index, :show]
  end
  scope "(:locale)", locale: /en|ja/ do
    resources :cities, only: [:index, :show]
  end
  scope ":locale", locale: /en|ja/ do
    resources :parks, only: [:index, :show], constraints: { id: /\d+/ }
  end
  scope "(:lang)" do
    resources :towns, only: [:index, :show]
  end
  get "files/:name", to: "pages#file", as: :file, defaults: { format: "json" }
  get "years/:year(/:month(/:day))", to: "pages#days", as: :days
  get "pages(/:page)", to: "pages#list", as: :list, defaults: { page: 1 }
  get "numbers/:id", to: "pages#number", as: :number, constraints: { id: /\d+/ }
  get "all/*rest", to: "pages#all", as: :all
  get "old", to: redirect("/about"), as: :old
  get "a.:kind", to: "pages#kind", as: :kind
  namespace(:admin) { resources :orders, only: [:show] }
end

class Place
  attr_reader :id
  def initialize(id) = @id = id
  def inspect = "#<Place #{id}>"
  def to_param = id && "#{id}-shop & co"
end

class PlainController < ActionController::Base; end
class LocaleController < ActionController::Base
  def default_url_options = { locale: "ja" }
end
class LangController < ActionController::Base
  def default_url_options = { lang: :fi, ref: "x y" }
end
class HostController < ActionController::Base
  def default_url_options = { host: "example.com", port: 81 }
end
class NoneController < ActionController::Base
  def default_url_options = { locale: nil }
end

def view(controller_class, script_name: "", **params)
  env = { "REQUEST_METHOD" => "GET", "HTTP_HOST" => "shop.test", "rack.url_scheme" => "http", "SERVER_NAME" => "shop.test", "SERVER_PORT" => "80",
          "SCRIPT_NAME" => script_name, "action_dispatch.request.path_parameters" => params }
  controller = controller_class.new
  controller.request = ActionDispatch::Request.new(env)
  controller.request.routes = Rails.application.routes
  controller.view_context
end

CALLS = {
  "root" => ->(v) { v.root_path }, "root q" => ->(v) { v.root_path(a: 1) },
  "about" => ->(v) { v.about_path }, "about #" => ->(v) { v.about_path(anchor: "a b/?#é") }, "about f" => ->(v) { v.about_path(format: :html) },
  "about script" => ->(v) { v.about_path(script_name: "/other") }, "about slash" => ->(v) { v.about_path(trailing_slash: true) },
  "about params" => ->(v) { v.about_path(params: { b: 2 }) }, "about only" => ->(v) { v.about_path(only_path: true) },
  "shops" => ->(v) { v.shops_path }, "shops q" => ->(v) { v.shops_path(z: "1&2", "b" => 3, a: [1, 2], h: { k: "v" }) },
  "shops q2" => ->(v) { v.shops_path(z: "1&2 é~*", b: 3, sort: :name, none: nil, yes: true, blank: "") },
  "shops {}" => ->(v) { v.shops_path({}) }, "shops f" => ->(v) { v.shops_path(:json) }, "shops too many" => ->(v) { v.shops_path(:json, 5) },
  "shop" => ->(v) { v.shop_path(5) }, "shop r" => ->(v) { v.shop_path(Place.new(7)) }, "shop s" => ->(v) { v.shop_path("a/b c?é") },
  "shop id:" => ->(v) { v.shop_path(id: 5) }, "shop id: r" => ->(v) { v.shop_path(id: Place.new(6), q: Place.new(8)) },
  "shop f" => ->(v) { v.shop_path(5, format: :pdf) }, "shop f2" => ->(v) { v.shop_path(5, :pdf) }, "shop f nil" => ->(v) { v.shop_path(5, format: nil) },
  "shop f blank" => ->(v) { v.shop_path(5, format: " ") }, "shop nil" => ->(v) { v.shop_path(nil) }, "shop empty" => ->(v) { v.shop_path("") },
  "shop new" => ->(v) { v.shop_path(Place.new(nil)) }, "shop none" => ->(v) { v.shop_path }, "shop q" => ->(v) { v.shop_path(5, q: 1, anchor: "x") },
  "shop arr" => ->(v) { v.shop_path([1, 2]) }, "shop false" => ->(v) { v.shop_path(false) }, "shop float" => ->(v) { v.shop_path(1.5, r: 2.5) },
  "shop both" => ->(v) { v.shop_path(5, id: 6) }, "shop action" => ->(v) { v.shop_path(5, action: "edit") }, "edit" => ->(v) { v.edit_shop_path(5) },
  "review" => ->(v) { v.shop_review_path(1, 2) }, "review one" => ->(v) { v.shop_review_path(2) }, "review keys" => ->(v) { v.shop_review_path(shop_id: 1, id: 2, x: 3) },
  "reviews" => ->(v) { v.shop_reviews_path(Place.new(3), page: 2) }, "reviews none" => ->(v) { v.shop_reviews_path },
  "guides" => ->(v) { v.guides_path }, "guides l" => ->(v) { v.guides_path("en") }, "guides l:" => ->(v) { v.guides_path(locale: "en", q: 1) },
  "guide" => ->(v) { v.guide_path(3) }, "guide r" => ->(v) { v.guide_path(Place.new(3), format: :pdf) }, "guide 2" => ->(v) { v.guide_path("en", 3) },
  "guide l:" => ->(v) { v.guide_path(3, locale: "en") }, "guide l nil" => ->(v) { v.guide_path(3, locale: nil) },
  "cities" => ->(v) { v.cities_path }, "city" => ->(v) { v.city_path(4) }, "city l:" => ->(v) { v.city_path(4, locale: "en") }, "city bad" => ->(v) { v.city_path(4, locale: "xx") },
  "parks" => ->(v) { v.parks_path }, "parks l" => ->(v) { v.parks_path("en", q: 1) }, "park" => ->(v) { v.park_path(4) }, "park 2" => ->(v) { v.park_path("en", 4) },
  "park bad" => ->(v) { v.park_path("xx", 4) }, "park bad id" => ->(v) { v.park_path("en", "4x") }, "park nl" => ->(v) { v.park_path("en", "4\n") }, "park l:" => ->(v) { v.park_path(4, locale: :ja) },
  "city 2" => ->(v) { v.city_path("en", 4) }, "city id:" => ->(v) { v.city_path(id: 4) }, "city f" => ->(v) { v.city_path(4, format: :json) }, "cities l" => ->(v) { v.cities_path("en") },
  "towns" => ->(v) { v.towns_path }, "town" => ->(v) { v.town_path(4) }, "town l:" => ->(v) { v.town_path(4, lang: "en") }, "town l nil" => ->(v) { v.town_path(4, lang: nil) },
  "town 2" => ->(v) { v.town_path("sv", 4) }, "town q" => ->(v) { v.town_path(4, q: 1) }, "town id:" => ->(v) { v.town_path(id: 4) },
  "file" => ->(v) { v.file_path("a.b") }, "file f" => ->(v) { v.file_path("a", format: "xml") }, "file same" => ->(v) { v.file_path("a", format: "json") },
  "days" => ->(v) { v.days_path(2026) }, "days m" => ->(v) { v.days_path(2026, 5) }, "days d" => ->(v) { v.days_path(2026, 5, 6) }, "days gap" => ->(v) { v.days_path(2026, day: 6) },
  "days m:" => ->(v) { v.days_path(year: 1, month: 2, day: nil) }, "list" => ->(v) { v.list_path }, "list 1" => ->(v) { v.list_path(1) }, "list 2" => ->(v) { v.list_path(2) },
  "list 1:" => ->(v) { v.list_path(page: "1", q: 2) }, "number" => ->(v) { v.number_path(5) }, "number bad" => ->(v) { v.number_path("x") },
  "all" => ->(v) { v.all_path("a/b") }, "old" => ->(v) { v.old_path(x: 1) }, "kind" => ->(v) { v.kind_path("b") }, "order" => ->(v) { v.admin_order_path(1, locale: "sv") },
  "url" => ->(v) { v.shop_url(5, q: 1) }, "link" => ->(v) { v.link_to("x", v.shop_path(5, a: 1, b: 2)) }, "parameters" => ->(v) { v.shop_path(5, ActionController::Parameters.new(q: 1).permit(:q)) },
}

VIEWS = {
  "plain" => -> { view(PlainController) },
  "plain at a shop" => -> { view(PlainController, controller: "shops", action: "show", id: "9", shop_id: "8", year: "1999", month: "1") },
  "plain at a guide" => -> { view(PlainController, script_name: "/app/", controller: "guides", action: "show", id: "9", locale: "fr", lang: "de") },
  "locale" => -> { view(LocaleController, controller: "guides", action: "index", locale: "ja") },
  "lang" => -> { view(LangController, script_name: "/app") },
  "host" => -> { view(HostController, controller: "towns", action: "show", id: "9", lang: "de") },
  "none" => -> { view(NoneController, controller: "cities", action: "show", id: "9", locale: "en") },
}

VIEWS.each do |name, make|
  puts "== #{name}"
  v = make.call
  CALLS.each do |call, block|
    answer = begin
      block.call(v)
    rescue ActionController::UrlGenerationError => e
      "#{e.class}: #{e.message[0, 120]}"
    rescue NoMethodError => e
      e.class.to_s
    end
    puts "#{call}: #{answer}"
  end
end

# url_options of the application's own, which answer something else each time
class UrlOptionsController < ActionController::Base
  attr_accessor :lang
  def url_options = { lang: lang }.merge(super)
end
class CurrentLangController < ActionController::Base
  def default_url_options = { lang: Thread.current[:lang] }
end
v = view(UrlOptionsController)
p v.towns_path, (v.controller.lang = "fi"; v.towns_path), v.town_path(3), (v.controller.lang = "sv"; v.town_path(3)), v.controller.towns_path
v = view(CurrentLangController)
p v.towns_path, (Thread.current[:lang] = "de"; v.towns_path)

# another request, or the same under another path
v = view(PlainController)
first = v.shops_path
v.controller.request = ActionDispatch::Request.new("SCRIPT_NAME" => "/mnt", "HTTP_HOST" => "shop.test", "rack.url_scheme" => "http")
v.controller.request.routes = Rails.application.routes
p first, v.shops_path, v.controller.shops_path
v.controller.request.script_name = "/other"
p v.shops_path, v.controller.shops_path

# the routes' own defaults, changed between two links
v = view(PlainController)
p v.about_path, (Rails.application.routes.default_url_options = { ref: "sv" }; v.about_path), (Rails.application.routes.default_url_options = {}; v.about_path)

# to_param is asked once, also for what Rails writes
class Turning
  def initialize = @@n = 0
  def to_param = (@@n += 1).to_s
end
v = view(PlainController)
p v.shop_path(Turning.new), v.shop_path(Turning.new, script_name: "/mount"), v.shop_path(Turning.new, anchor: :top), v.shop_path(Turning.new, q: 1)

# another controller
v.assign_controller(view(LocaleController, script_name: "/l").controller)
p v.shops_path, v.guide_path(3)

# A controller's own, a view without one, and the routes' own helpers
c = LocaleController.new
c.request = ActionDispatch::Request.new("HTTP_HOST" => "shop.test", "rack.url_scheme" => "http")
p c.guide_path(3), c.about_path, c.send(:town_path, id: 4)
p Rails.application.routes.url_helpers.guide_path(3, locale: "en"), Rails.application.routes.url_helpers.shop_path(5, q: 1)

# The defaults of the routes themselves
Rails.application.routes.default_url_options = { locale: "sv" }
v = view(PlainController)
p v.guide_path(id: 3), v.about_path
Rails.application.routes.default_url_options = { host: "x.test" }
p view(PlainController).guide_path("en", 3), view(PlainController).shop_path(3, q: 1)
