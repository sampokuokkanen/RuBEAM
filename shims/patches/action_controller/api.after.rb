# RuBEAM: the same as for ActionController::Base (see base.after.rb): ActionController's
# railtie includes and extends these from a load hook at boot, in an API-only app's
# controllers too.
require "abstract_controller/railties/routes_helpers"

module ActionController
  class API
    include ActionDispatch::Routing::RouteSet::MountedHelpers
    extend AbstractController::Railties::RoutesHelpers::AppRoutes
  end
end

# The helpers of the application's routes, as rubeam/app_routes.rb gives them to
# ActionController::Base. Here and not there, where every app without an API controller
# would load this class.
if defined?(Rails::Application)
  module ActionController
    class API
      include ActionDispatch::Routing::RouteHelpers

      def self._routes = Rails.application.routes
      def _routes = Rails.application.routes

      def optimize_routes_generation?
        _routes.optimize_routes_generation? && ActionDispatch::Routing::RouteSet.optimizable_default_url_options?(default_url_options)
      end
    end
  end
end
