# Numbers and strings with a to_param of the program's own: URL helpers ask it
require "action_controller"
require "action_dispatch"

module Rails
  class Railtie; end
end

class Integer
  def to_param = "n#{self}"
end

class String
  def to_param = upcase
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw { resources(:shops) { resources :books } }
helpers = ROUTES.url_helpers
puts helpers.shop_path(1), helpers.shop_path("a b"), helpers.shop_book_path(1, "x"), helpers.shop_path(1, q: 2), helpers.shops_path
