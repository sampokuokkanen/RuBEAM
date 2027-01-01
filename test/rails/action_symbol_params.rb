# A program's own Symbol#to_param in the paths it makes
require "action_controller"
class Symbol
  def to_param = name.tr("_", "-")
end
routes = ActionDispatch::Routing::RouteSet.new
routes.draw { resources :shops }
view = routes.url_helpers
p view.shop_path(:some_slug), view.shop_path("some_slug"), view.shop_path(:plain), view.shop_path(1, q: :a_b)
