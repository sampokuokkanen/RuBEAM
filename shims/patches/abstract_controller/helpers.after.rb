
# RuBEAM: Rails builds each controller an anonymous module of view helpers.
# Modules are closed here, so a controller keeps the list of helper modules and
# the names of its own methods that views may call; views ask that list.
module AbstractController
  module Helpers
    class HelperSet # :nodoc:
      attr_reader :modules, :controller_methods

      def initialize(modules = [], controller_methods = [])
        @modules = modules
        @controller_methods = controller_methods
      end

      def include?(mod) = @modules.include?(mod)
      def with_module(mod) = include?(mod) ? self : HelperSet.new([mod] + @modules, @controller_methods)
      def with_methods(names) = HelperSet.new(@modules, @controller_methods | names)
    end

    module ClassMethods
      # Jbuilder includes this module in ActionController::API once that's loaded.
      # A class has all its methods from the start here, so API's caching module
      # found a helper_method to call, before there was a set to put it in.
      def respond_to?(name, all = false)
        return false if name == :helper_method && !helpers_set_up?
        super
      end

      def helpers_set_up? # :nodoc:
        k = self
        while k
          return true if k.instance_variable_get(:@_helpers)
          k = k.superclass
        end
        false
      end

      def helper_method(*methods)
        names = methods.flatten.map(&:to_sym)
        self._helper_methods = (_helper_methods + names).freeze
        self._helpers = _helpers.with_methods(names)
      end

      def helper(*args, &block)
        raise NotImplementedError, "helper with a block isn't supported by RuBEAM: put the methods in a module" if block

        set = _helpers
        modules_for_helpers(args).each { |mod| set = set.with_module(mod) }
        self._helpers = set
      end

      def clear_helpers
        self._helpers = HelperSet.new([], _helper_methods)
        default_helper_module! unless anonymous?
      end

      private
        def define_helpers_module(klass, helpers = nil) = helpers || HelperSet.new

        # (a class made of ActionController::API before Jbuilder's hook: `inherited` isn't its yet)
        def default_helper_module!
          return unless helpers_set_up?

          helper_prefix = name.delete_suffix("Controller")
          helper(helper_prefix)
        rescue NameError => e
          raise unless e.missing_name?("#{helper_prefix}Helper")
        end
    end
  end
end
