# RuBEAM: finds a template's partials with Prism in Rails (`config.action_view.render_tracker = :ruby`), which a compiled
# program hasn't got: the tracker that searches the template's text does it here.
require "action_view/dependency_tracker/erb_tracker"

module ActionView
  class DependencyTracker
    class RubyTracker < ERBTracker # :nodoc:
    end
  end
end
