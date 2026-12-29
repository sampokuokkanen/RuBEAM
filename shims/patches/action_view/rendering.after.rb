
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

# RuBEAM: `render plain: "ok"` makes a view, a renderer and a template that gives the
# text back. Here the text is the body, with the event of its rendering and what it leaves
# in the controller: its format, first in the lookup context's (8 us -> 3). Not for a
# controller that has one of these methods from elsewhere.
module ActionView
  module Rendering
    RUBEAM_OWN = [:view_context, :view_context_class, :view_assigns, :view_renderer, :_render_template, # :nodoc:
      :_process_render_template_options].freeze

    module ClassMethods
      def __texts_alone? # :nodoc:
        alone = __native__(:Facts, :get, :texts_alone, self, :methods)
        return alone unless :__missing__ == alone

        rails = [Rendering, Layouts, AbstractController::Rendering]
        rails << ActionController::Streaming if defined?(ActionController::Streaming)
        alone = RUBEAM_OWN.all? { |m| rails.include?(instance_method(m).owner) }
        __native__(:Facts, :keep, :texts_alone, self, alone, :methods)
      end
    end

    def render_to_body(options = {}, &block)
      _process_options(options)
      if (text = __native__(:View, :text_only, options)) && self.class.__texts_alone?
        context = lookup_context
        context.__text_first
        ActiveSupport::Notifications.instrument("render_template.action_view", identifier: "text template", layout: nil, locals: {}) { text }
        @_rendered_format = Template::Types[:text]
        return text
      end
      _process_render_template_options(options)
      _render_template(options, &block)
    end
  end
end
