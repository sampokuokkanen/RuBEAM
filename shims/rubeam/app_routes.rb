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

    # (UrlFor's, which Rails includes in a view class of each controller's)
    class_attribute :default_url_options, default: {}

    # A page's links are made for one request, whose url_options Rails' controllers keep too. An application's own
    # url_options (in its controller, or a helper) is asked at each link, and so is a mailer's.
    def __path_base
      controller = @_controller
      if !@__path_base.nil? && @__path_base_for.equal?(controller)
        request = controller.request
        return @__path_base if @__path_base_request.equal?(request) && @__path_base_script == request.script_name
      end
      base = super
      if controller.is_a?(ActionController::UrlFor) && (request = controller.request) &&
         controller.method(:url_options).owner.equal?(ActionController::UrlFor) && method(:url_options).owner.equal?(ActionView::RoutingUrlFor)
        @__path_base_for = controller
        @__path_base_request = request
        @__path_base_script = request.script_name
        @__path_base = base
      end
      base
    end
  end
end
