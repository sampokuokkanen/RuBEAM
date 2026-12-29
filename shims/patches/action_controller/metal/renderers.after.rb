# RuBEAM: a render looks in its options for each renderer in turn (json, js, xml, ...),
# asking the class for its own ones and the module for the rest: the class's list is kept
# until a setting changes, and the options are gone through once (1 us -> 0.4).
module ActionController
  module Renderers
    alias_method :__rails_render_to_body_with_renderer, :_render_to_body_with_renderer

    def _render_to_body_with_renderer(options) # :nodoc:
      klass = self.class
      names = __native__(:Facts, :get, :renderers, klass)
      if :__missing__ == names
        # (apart, as it takes longer to find out, and no setting changes it)
        own = __native__(:Facts, :get, :own_renderers, klass, :methods)
        if :__missing__ == own
          own = [Renderers, Renderers::All].include?(klass.instance_method(:_all_renderers).owner)
          __native__(:Facts, :keep, :own_renderers, klass, own, :methods)
        end
        names = __native__(:Facts, :keep, :renderers, klass, own && _all_renderers.to_a)
      end
      return if names && !__native__(:View, :any_key, options, names)

      __rails_render_to_body_with_renderer(options)
    end
  end
end
