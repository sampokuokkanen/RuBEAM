
# Corundum: Rails writes each controller a `_layout` method from source text
# (`class_eval`) when the class is made and when `layout` is called. Here one
# method reads the same settings — the class's `layout`, its conditions, the
# name it implies — and goes on to the superclass where the generated code
# calls super.
module ActionView
  module Layouts
    module ClassMethods
      def _write_layout_method # :nodoc:
      end

      def __resolve_layout(controller, lookup_context, formats, keys) # :nodoc:
        return __default_layout(controller, lookup_context, formats, keys) unless controller.send(:_conditional_layout?)

        case (layout = _layout)
        when String
          layout
        when Symbol
          found = controller.send(layout)
          return __implied_layout(controller, lookup_context, formats, keys) if found.nil?
          unless found.is_a?(String) || !found
            raise ArgumentError, "Your layout method :#{layout} returned #{found}. It " \
              "should have returned a String, false, or nil"
          end
          found
        when Proc
          found = layout.arity == 0 ? controller.instance_exec(&layout) : controller.instance_exec(controller, &layout)
          return __implied_layout(controller, lookup_context, formats, keys) if found.nil?
          found
        when false
          nil
        when true
          raise ArgumentError, "Layouts must be specified as a String, Symbol, Proc, false, or nil"
        else
          __default_layout(controller, lookup_context, formats, keys)
        end
      end

      # (Rails' name_clause: an anonymous class asks its superclass)
      def __default_layout(controller, lookup_context, formats, keys) # :nodoc:
        name ? __implied_layout(controller, lookup_context, formats, keys) : __super_layout(controller, lookup_context, formats, keys)
      end

      # (Rails' default_behavior)
      def __implied_layout(controller, lookup_context, formats, keys) # :nodoc:
        implied = send(:_implied_layout_name)
        prefixes = /\blayouts/.match?(implied) ? [] : ["layouts"]
        lookup_context.find(implied, prefixes, false, keys, { formats: formats }) ||
          __super_layout(controller, lookup_context, formats, keys)
      end

      def __super_layout(controller, lookup_context, formats, keys) # :nodoc:
        sup = superclass
        sup.respond_to?(:__resolve_layout) ? sup.__resolve_layout(controller, lookup_context, formats, keys) : nil
      end
    end
  end
end

module ActionView
  module Layouts
    def _layout(lookup_context, formats, keys)
      self.class.__resolve_layout(self, lookup_context, formats, keys)
    end
  end
end
