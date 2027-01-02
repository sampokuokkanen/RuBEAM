# The paths of railtie_paths_in_views, called as a page does: from inside the view, and again once the view
# has used them (RuBEAM.Native.Routes.quick)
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

module PathCalls
  NAMES = ["root", "root q", "about", "about #", "about f", "about script", "about slash", "about params", "about only", "shops", "shops q", "shops q2", "shops {}", "shops f", "shops too many", "shop", "shop r", "shop s", "shop id:", "shop id: r", "shop f", "shop f2", "shop f nil", "shop f blank", "shop nil", "shop empty", "shop new", "shop none", "shop q", "shop arr", "shop false", "shop float", "shop both", "shop action", "edit", "review", "review one", "review keys", "reviews", "reviews none", "guides", "guides l", "guides l:", "guide", "guide r", "guide 2", "guide l:", "guide l nil", "cities", "city", "city l:", "city bad", "parks", "parks l", "park", "park 2", "park bad", "park bad id", "park nl", "park l:", "city 2", "city id:", "city f", "cities l", "towns", "town", "town l:", "town l nil", "town 2", "town q", "town id:", "file", "file f", "file same", "days", "days m", "days d", "days gap", "days m:", "list", "list 1", "list 2", "list 1:", "number", "number bad", "all", "old", "kind", "order", "url", "link", "parameters"]
  def path_of(call)
    case call
    when "root" then root_path
    when "root q" then root_path(a: 1)
    when "about" then about_path
    when "about #" then about_path(anchor: "a b/?#é")
    when "about f" then about_path(format: :html)
    when "about script" then about_path(script_name: "/other")
    when "about slash" then about_path(trailing_slash: true)
    when "about params" then about_path(params: { b: 2 })
    when "about only" then about_path(only_path: true)
    when "shops" then shops_path
    when "shops q" then shops_path(z: "1&2", "b" => 3, a: [1, 2], h: { k: "v" })
    when "shops q2" then shops_path(z: "1&2 é~*", b: 3, sort: :name, none: nil, yes: true, blank: "")
    when "shops {}" then shops_path({})
    when "shops f" then shops_path(:json)
    when "shops too many" then shops_path(:json, 5)
    when "shop" then shop_path(5)
    when "shop r" then shop_path(Place.new(7))
    when "shop s" then shop_path("a/b c?é")
    when "shop id:" then shop_path(id: 5)
    when "shop id: r" then shop_path(id: Place.new(6), q: Place.new(8))
    when "shop f" then shop_path(5, format: :pdf)
    when "shop f2" then shop_path(5, :pdf)
    when "shop f nil" then shop_path(5, format: nil)
    when "shop f blank" then shop_path(5, format: " ")
    when "shop nil" then shop_path(nil)
    when "shop empty" then shop_path("")
    when "shop new" then shop_path(Place.new(nil))
    when "shop none" then shop_path
    when "shop q" then shop_path(5, q: 1, anchor: "x")
    when "shop arr" then shop_path([1, 2])
    when "shop false" then shop_path(false)
    when "shop float" then shop_path(1.5, r: 2.5)
    when "shop both" then shop_path(5, id: 6)
    when "shop action" then shop_path(5, action: "edit")
    when "edit" then edit_shop_path(5)
    when "review" then shop_review_path(1, 2)
    when "review one" then shop_review_path(2)
    when "review keys" then shop_review_path(shop_id: 1, id: 2, x: 3)
    when "reviews" then shop_reviews_path(Place.new(3), page: 2)
    when "reviews none" then shop_reviews_path
    when "guides" then guides_path
    when "guides l" then guides_path("en")
    when "guides l:" then guides_path(locale: "en", q: 1)
    when "guide" then guide_path(3)
    when "guide r" then guide_path(Place.new(3), format: :pdf)
    when "guide 2" then guide_path("en", 3)
    when "guide l:" then guide_path(3, locale: "en")
    when "guide l nil" then guide_path(3, locale: nil)
    when "cities" then cities_path
    when "city" then city_path(4)
    when "city l:" then city_path(4, locale: "en")
    when "city bad" then city_path(4, locale: "xx")
    when "parks" then parks_path
    when "parks l" then parks_path("en", q: 1)
    when "park" then park_path(4)
    when "park 2" then park_path("en", 4)
    when "park bad" then park_path("xx", 4)
    when "park bad id" then park_path("en", "4x")
    when "park nl" then park_path("en", "4\n")
    when "park l:" then park_path(4, locale: :ja)
    when "city 2" then city_path("en", 4)
    when "city id:" then city_path(id: 4)
    when "city f" then city_path(4, format: :json)
    when "cities l" then cities_path("en")
    when "towns" then towns_path
    when "town" then town_path(4)
    when "town l:" then town_path(4, lang: "en")
    when "town l nil" then town_path(4, lang: nil)
    when "town 2" then town_path("sv", 4)
    when "town q" then town_path(4, q: 1)
    when "town id:" then town_path(id: 4)
    when "file" then file_path("a.b")
    when "file f" then file_path("a", format: "xml")
    when "file same" then file_path("a", format: "json")
    when "days" then days_path(2026)
    when "days m" then days_path(2026, 5)
    when "days d" then days_path(2026, 5, 6)
    when "days gap" then days_path(2026, day: 6)
    when "days m:" then days_path(year: 1, month: 2, day: nil)
    when "list" then list_path
    when "list 1" then list_path(1)
    when "list 2" then list_path(2)
    when "list 1:" then list_path(page: "1", q: 2)
    when "number" then number_path(5)
    when "number bad" then number_path("x")
    when "all" then all_path("a/b")
    when "old" then old_path(x: 1)
    when "kind" then kind_path("b")
    when "order" then admin_order_path(1, locale: "sv")
    when "url" then shop_url(5, q: 1)
    when "link" then link_to("x", shop_path(5, a: 1, b: 2))
    when "parameters" then shop_path(5, ActionController::Parameters.new(q: 1).permit(:q))
    end
  end

  def own = [cities_path, towns_path(q: 1)]
  def twice(shop) = [shop_path(shop), shop_path(shop, page: 2), shop_reviews_path(shop_id: shop)]
end
class ActionView::Base
  include PathCalls
end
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
  seen = 3.times.map do
    v = make.call
    PathCalls::NAMES.map do |call|
      answer = begin
        v.path_of(call)
      rescue ActionController::UrlGenerationError => e
        "#{e.class}: #{e.message[0, 120]}"
      rescue NoMethodError => e
        e.class.to_s
      end
      "#{call}: #{answer}"
    end
  end
  puts "== #{name}", seen[0]
  seen[1..].each { |again| p((again - seen[0]) + (seen[0] - again)) }
end

# a parameter that's asked each time, and one that raises
class Counted
  def initialize = @n = 0
  def to_param = "p#{object_id == 0}"
end
class Broken
  def to_param = raise(ArgumentError, "no param")
end
v = view(PlainController)
2.times do
  p v.twice(Counted.new), v.twice(:sym), v.twice("x y")
  begin
    v.twice(Broken.new)
  rescue ArgumentError => e
    p e.message
  end
end

# other routes under the same names
p view(PlainController).twice(1)
Rails.application.routes.draw do
  scope("/moved") { resources(:shops, path: "stores") { resources :reviews } }
  resources :cities, :towns
end
p view(PlainController).twice(1), view(PlainController).twice(1), view(LocaleController).twice(2)

# the view goes to another controller
v = view(PlainController)
p v.twice(1)
v.assign_controller(view(LocaleController).controller)
p v.twice(1)

# a default that's changed between two calls
v = view(PlainController)
p v.twice(1)
Rails.application.routes.default_url_options[:x] = 1
Rails.application.routes.default_url_options = { ref: "r" }
p view(PlainController).twice(1)
Rails.application.routes.default_url_options = {}
p view(PlainController).twice(1)

# what an argument is asked, also where Rails makes the path in the end
class Asked
  def to_param = (puts("asked"); "a")
end
module PathCalls
  def only(x) = city_path(x, only_path: true)
  def list(x) = city_path(x, tags: ["a"])
end
v = view(PlainController)
3.times { p v.only(Asked.new), v.list(Asked.new) }

# a class of views with a method of the helper's name, which calls super
class Page < ActionView::Base
  # (RuBEAM's ActionView::Base has the routes' helpers, CRuby's is given them)
  include Rails.application.routes.url_helpers unless defined?(RuBEAM)
  def compiled_method_container = self.class
  def go(x) = [town_path(x), town_path(x, q: 1)]
  def self.make
    controller = PlainController.new
    controller.request = ActionDispatch::Request.new("REQUEST_METHOD" => "GET", "HTTP_HOST" => "shop.test", "rack.url_scheme" => "http", "SCRIPT_NAME" => "")
    new(ActionView::LookupContext.new([]), {}, controller)
  end
end
class RefPage < Page
  def town_path(x, **options) = super(x, **options, ref: 1)
end
class ShutPage < Page
  def town_path(x, **options)
    return "/shut" if x == 7
    super
  end
end
3.times { p Page.make.go(1), RefPage.make.go(1), ShutPage.make.go(1), ShutPage.make.go(7) }

# and one that gets its method after the helper was used
Page.class_eval("def town_path(x, **options) = '/late'")
p Page.make.go(1), RefPage.make.go(1)

# a part in brackets that has no key in it is always there; and a to_param that counts is asked once a call
Rails.application.routes.draw do
  get "plain(/text)", to: "pages#plain", as: :plain
  resources(:shops) { resources :reviews, only: [:show] }
end
class Steps
  include RuBEAM::Holder if defined?(RuBEAM::Holder)
  def initialize = @n = 0
  def to_param = (@n += 1).to_s
end
module PathCalls
  def brackets = plain_path
  def counted(c) = shop_path(c)
  def review(c, *more) = shop_review_path(c, *more)
end
v = view(PlainController)
p 3.times.map { v.brackets }
# (a class of its own, which hasn't used these helpers before)
class StepPage < ActionView::Base
  include Rails.application.routes.url_helpers unless defined?(RuBEAM)
  def compiled_method_container = self.class
end
page = StepPage.new(ActionView::LookupContext.new([]), {}, v.controller)
steps = Steps.new
p 3.times.map { page.counted(steps) }, page.review(1, 2), page.review(steps, { id: 3 }), page.review(steps, { id: 4 }), page.review(steps, 5)

# a class of views with a method_missing of its own, that answers for one of a helper's calls
class AnyPage < ActionView::Base
  def compiled_method_container = self.class
  def go(x) = shop_path(x)
  def method_missing(name, *args, **options)
    return "/special" if name == :shop_path && args == [7]
    return "/shops/#{args[0]}" if name == :shop_path && !defined?(RuBEAM)
    super
  end
  def respond_to_missing?(name, all = false) = name == :shop_path || super
end
any = AnyPage.new(ActionView::LookupContext.new([]), {}, v.controller)
3.times { p any.go(1), any.go(7) }
