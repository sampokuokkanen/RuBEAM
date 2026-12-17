
# Corundum: no view class per controller (classes are closed): the app's view
# helpers are ActionView::Base's own (Corundum.Views.helpers), and its views
# are instances of ActionView::Base.
module ActionView
  module Rendering
    module ClassMethods
      def build_view_context_class(klass, supports_path, routes, helpers) = klass
    end
  end
end
