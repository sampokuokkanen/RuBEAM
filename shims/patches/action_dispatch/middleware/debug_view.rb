# Corundum: Rails' HTML error pages for development, as plain text.
module ActionDispatch
  class DebugView # :nodoc:
    def initialize(assigns)
      @assigns = assigns
    end

    def render(template: nil, **)
      e = @assigns[:exception]
      e ? "#{e.class}: #{e.message}" : template.to_s
    end
  end
end
