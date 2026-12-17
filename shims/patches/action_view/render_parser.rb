# Corundum: finds `render` calls in a template's source with Prism, for template
# digests in development. Not in a compiled program.
module ActionView
  class RenderParser # :nodoc:
    ALL_KNOWN_KEYS = [:partial, :template, :layout, :formats, :locals, :object, :collection, :as, :status, :content_type, :location, :spacer_template]
    RENDER_TYPE_KEYS = [:partial, :template, :layout]

    def initialize(name, code)
    end

    def render_calls = []
  end
end
