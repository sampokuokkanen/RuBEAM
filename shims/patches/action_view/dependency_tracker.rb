# RuBEAM: which templates a template renders, for its digest (so a changed
# partial expires a fragment in development). A compiled program's templates
# don't change, so nothing is tracked.
module ActionView
  class DependencyTracker # :nodoc:
    class RubyTracker; end
    class ERBTracker; end

    def self.find_dependencies(name, template, view_paths = nil) = []
    def self.register_tracker(extension, tracker) = nil
    def self.remove_tracker(handler) = nil
    def self.eager_load! = nil
  end
end
