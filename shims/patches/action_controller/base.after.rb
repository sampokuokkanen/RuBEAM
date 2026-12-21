# Corundum: ActionController's railtie changes ActionController::Base from a
# load hook at boot: `include app.routes.mounted_helpers`, `extend
# AbstractController::Railties::RoutesHelpers.with(app.routes)`. A class's
# ancestors are fixed when the program is compiled, so both modules are
# included here, and the hook finds them there (an include or extend of a
# module a class has already changes nothing). Each is one module for every
# route set (see action_dispatch/routing/route_set.after.rb and
# abstract_controller/railties/routes_helpers.rb).
require "abstract_controller/railties/routes_helpers"

module ActionController
  class Base
    include ActionDispatch::Routing::RouteSet::MountedHelpers
    extend AbstractController::Railties::RoutesHelpers::AppRoutes
  end
end
