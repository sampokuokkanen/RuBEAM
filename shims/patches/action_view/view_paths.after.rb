# RuBEAM: `prepend_view_path` in a class's body (Rails::ApplicationController)
# uses PathRegistry through a method, which the loader can't see: here before
# the class, where Ruby's autoload would load it.
require "action_view/path_registry"

# RuBEAM: a controller's lookup context starts with its class's view paths and prefixes,
# each a walk up its superclasses or two calls: kept until a setting changes.
module ActionView
  module ViewPaths
    module ClassMethods
      # [view paths, prefixes (nil: the controller has a method of its own for them)]
      def __lookup_start # :nodoc:
        kept = __native__(:Facts, :get, :lookup_start, self)
        return kept unless :__missing__ == kept

        # (apart, as it takes longer to find out, and no setting changes it)
        own = __native__(:Facts, :get, :own_prefixes, self, :methods)
        if :__missing__ == own
          own = instance_method(:_prefixes).owner == ViewPaths
          __native__(:Facts, :keep, :own_prefixes, self, own, :methods)
        end
        __native__(:Facts, :keep, :lookup_start, self, [_view_paths, own ? _prefixes : nil])
      end
    end

    def lookup_context
      @_lookup_context ||= begin
        paths, prefixes = self.class.__lookup_start
        ActionView::LookupContext.new(paths, details_for_lookup, prefixes || _prefixes)
      end
    end
  end
end
