# frozen_string_literal: true

# In development and test, Rails draws the routes at the first request (or the
# first call of a url helper, through method_missing), to boot faster. The routes
# are compiled into the program here, so there's nothing to put off: a plain
# RouteSet, which the application's finisher loads at boot as in production.
require "action_dispatch/routing/route_set"

module Rails
  class Engine
    class LazyRouteSet < ActionDispatch::Routing::RouteSet
      def self.new(*args) = ActionDispatch::Routing::RouteSet.new(*args)
    end
  end
end
