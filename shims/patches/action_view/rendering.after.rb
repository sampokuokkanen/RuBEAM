
# RuBEAM: no view class per controller (classes are closed): the app's view
# helpers are ActionView::Base's own (RuBEAM.Views.helpers), and its views
# are instances of ActionView::Base. So there's one for them all, with no template
# cache of its own to compare.
module ActionView
  module Rendering
    module ClassMethods
      def build_view_context_class(klass, supports_path, routes, helpers) = klass
      def view_context_class = ActionView::LookupContext.view_context_class
    end
  end
end

# RuBEAM: a locale set during the action goes to its lookup context (lookup_context.after.rb).
module ActionView
  module Rendering
    def process(...) # :nodoc:
      outer, LookupContext.following = LookupContext.following, lookup_context
      super
    ensure
      LookupContext.following = outer
    end
  end
end
