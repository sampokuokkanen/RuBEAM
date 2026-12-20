# Corundum: no finalizer. Rails removes an inline template's method once the
# template is collected; a value has no identity to be collected on its own, so
# the method stays (as it would in Rails if the template were kept).
module ActionView
  class Template
    class Inline < Template
      def compile(mod)
        super
      end
    end
  end
end
