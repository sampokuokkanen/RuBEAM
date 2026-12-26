# An application's controllers and views have the helpers of its routes
# (`posts_path`): Rails includes `routes.url_helpers` in each as it's defined
# (AbstractController::Railties::RoutesHelpers, ActionView::Rendering). Loaded
# by RuBEAM.Loader with an application that has Action Controller.
module ActionController
  class Base
    include ActionDispatch::Routing::RouteHelpers

    def self._routes = Rails.application.routes
    def _routes = Rails.application.routes

    # (protected in UrlFor: a view asks its controller, both having UrlFor)
    def optimize_routes_generation?
      _routes.optimize_routes_generation? && ActionDispatch::Routing::RouteSet.optimizable_default_url_options?(default_url_options)
    end
  end
end

module ActionView
  class Base
    include ActionView::RoutingUrlFor
    include ActionDispatch::Routing::RouteHelpers

    def self._routes = Rails.application.routes
    def _routes = Rails.application.routes
  end
end
