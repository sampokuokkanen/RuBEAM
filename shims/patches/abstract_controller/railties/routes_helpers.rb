# Corundum: replaces Rails' file. Rails builds a module at boot
# (`Module.new { define_method(:inherited) { … } }`) that includes the
# application's URL helpers in each controller class as it's defined, and
# extends ActionController::Base with it from a load hook. Classes and their
# ancestors are fixed when the program is compiled, so the module is a named
# one, extended in ActionController::Base's body
# (action_controller/base.after.rb), and its controllers find the helpers of
# the application's routes through `_routes` (see
# action_dispatch/routing/route_set.after.rb, RouteHelpers).
module AbstractController
  module Railties
    module RoutesHelpers
      module AppRoutes
      end

      def self.with(routes, include_path_helpers = true)
        AppRoutes
      end
    end
  end
end
