
# Corundum: a route set is one object, filled while it's drawn and then
# published to every process (see Corundum::Holder). Its URL helpers are
# methods of one object (or of the classes that include RouteHelpers), not of
# modules built at run time.
require "corundum/holder"

module ActionDispatch
  module Routing
    # `users_path`, `user_url(3)`: the helpers of this object's `_routes`
    module RouteHelpers
      def method_missing(name, *args, &block)
        helper = _routes.named_routes.helper(name)
        return super unless helper
        helper.call_for(self, name, args)
      end

      def respond_to_missing?(name, include_private = false)
        !_routes.named_routes.helper(name).nil? || super
      end
    end

    class RouteSet
      include Corundum::Holder

      # what `routes.url_helpers` is
      class UrlHelpers
        include UrlFor
        include RouteHelpers

        def initialize(routes, supports_path)
          @_routes = routes
          @supports_path = supports_path
        end

        def _routes = @_routes
        def _generate_paths_by_default = @supports_path
        def default_url_options = {}
        def url_options = {}
        def optimize_routes_generation? = @_routes.optimize_routes_generation?
        def inspect = "#<#{self.class}>"
      end

      # a helper and how it makes its URL
      class NamedHelper
        attr_reader :helper, :path

        def initialize(helper, path, custom)
          @helper = helper
          @path = path
          @custom = custom
        end

        def call_for(target, name, args)
          return @helper.call(target, args, @path) if @custom

          options = nil
          case args.last
          when Hash then options = args.last
          when ActionController::Parameters then options = args.last.to_h
          end
          args = args[0...-1] if options

          @helper.call(target, name, args, options, @path ? PATH : UNKNOWN)
        end
      end

      class NamedRouteCollection
        include Corundum::Holder

        def initialize
          @routes = {}
          @helpers = {}
        end

        def helper(name) = @helpers[name]
        def route_defined?(name) = @helpers.key?(name.to_sym)
        def helper_names = helper_name_symbols.map(&:to_s)

        def helper_name_symbols
          paths, urls = @helpers.keys.partition { |n| @helpers[n].path }
          paths + urls
        end

        def clear!
          @routes = {}
          @helpers = {}
        end
        alias clear clear!

        def add(name, route)
          @routes[name.to_sym] = route
          add_helpers(name, UrlHelper.create(route, route.defaults, name), false)
        end
        alias []= add

        def add_url_helper(name, defaults, &block)
          add_helpers(name, CustomUrlHelper.new(name, defaults, &block), true)
          self
        end

        private
          def add_helpers(name, helper, custom)
            @helpers[:"#{name}_path"] = NamedHelper.new(helper, true, custom)
            @helpers[:"#{name}_url"] = NamedHelper.new(helper, false, custom)
          end
      end

      attr_accessor :script_namer

      def finalize!
        return if @finalized
        @append.each { |blk| eval_block(blk) }
        @finalized = true
        @set.matcher
        @formatter.eager_load!
        __native__(:Holder, :publish, self)
        nil
      end

      def clear!
        @finalized = false
        @named_routes.clear!
        @set.clear
        @formatter.clear
        @polymorphic_mappings = {}
        @prepend.each { |blk| eval_block(blk) }
      end

      def url_helpers(supports_path = true) = UrlHelpers.new(self, supports_path)
      def generate_url_helpers(supports_path) = url_helpers(supports_path)

      # engines' helpers (`blog.posts_path`)
      def define_mounted_helper(name, script_namer = nil)
        MountedHelpers.add(name, self, script_namer)
      end

      # (for an engine: below where it's mounted)
      def optimize_routes_generation?
        @script_namer.nil? && RouteSet.optimizable_default_url_options?(default_url_options)
      end

      def find_script_name(options)
        if @script_namer && options[:script_name].blank?
          options.delete(:script_name)
          return @script_namer.call(options)
        end
        options.delete(:script_name) || relative_url_root || ""
      end

      module MountedHelpers
        def self.table = __native__(:Pool, :reg_get, :mounted_helpers) || {}

        def self.add(name, routes, script_namer)
          return if table.key?(name.to_sym)
          __native__(:Pool, :reg_put, :mounted_helpers, table.merge(name.to_sym => [routes, script_namer]))
        end
      end
    end
  end
end
