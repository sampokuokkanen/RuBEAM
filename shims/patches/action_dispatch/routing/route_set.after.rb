
# RuBEAM: a route set is one object, filled while it's drawn and then
# published to every process (see RuBEAM::Holder). Its URL helpers are
# methods of one object (or of the classes that include RouteHelpers), not of
# modules built at run time.
require "rubeam/holder"

module ActionDispatch
  module Routing
    # `users_path`, `user_url(3)`: the helpers of this object's `_routes`
    module RouteHelpers
      def method_missing(name, *args, &block)
        helper = _routes.named_routes.helper(name)
        return helper.call_for(self, name, args) if helper && (!helper.path || _path_helpers?)
        # (`main_app`, `blog`: a mounted engine's name)
        mounted, script_namer = RouteSet::MountedHelpers.table[name] if args.empty?
        return super unless mounted
        RoutesProxy.new(mounted, _routes_context, mounted.url_helpers, script_namer)
      end

      def respond_to_missing?(name, include_private = false)
        helper = _routes.named_routes.helper(name)
        (helper && (!helper.path || _path_helpers?)) || RouteSet::MountedHelpers.table.key?(name) || super
      end

      # (a mailer and its views have the `_url` ones only: rubeam/mailer_routes.rb)
      def _path_helpers? = true
    end

    class RouteSet
      include RuBEAM::Holder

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

      # what `include Rails.application.routes.url_helpers` includes (the loader writes this name)
      module ApplicationUrlHelpers
        extend ActiveSupport::Concern
        include UrlFor
        include RouteHelpers

        def _routes = @_routes || Rails.application.routes

        module ClassMethods
          def _routes = Rails.application.routes
        end

        private
          def _generate_paths_by_default = true
      end

      # a helper and how it makes its URL
      class NamedHelper
        attr_reader :helper, :path

        def initialize(helper, path, custom)
          @helper = helper
          @path = path
          @custom = custom
          @parts = path && !custom && helper.__path_parts
        end

        def call_for(target, name, args)
          if @parts && (path = @helper.__path(target, @parts, args))
            return path
          end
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
        include RuBEAM::Holder

        # `posts_path(3)` with nothing but the route's segments is their text joined with the
        # route's (RuBEAM.Native.Routes.path). What else can change a path goes Rails' way.
        class UrlHelper
          def __path_parts = nil

          class OptimizedUrlHelper < UrlHelper
            IN_PATH = [:script_name, :original_script_name, :trailing_slash, :params, :anchor].freeze

            # The path's pieces, an argument's as its index; nil when there's more to it
            def __path_parts
              return if @requirements || IN_PATH.any? { |key| @options.key?(key) }
              @route.__path_parts(@required_parts)
            end

            def __path(target, parts, args)
              return unless args.size == @arg_size && target.send(:optimize_routes_generation?)

              routes = target._routes
              return unless @options_optimizable || !default_url_options?(target)

              options = target.url_options
              defaults = routes.default_url_options
              script_name = nil
              unless options.empty? && defaults.empty?
                return if options.key?(:original_script_name) || options.key?(:trailing_slash) || options.key?(:params) || options.key?(:anchor)
                return if IN_PATH.any? { |key| defaults.key?(key) }
                script_name = options[:script_name]
              end
              script_name ||= routes.relative_url_root || ""

              if routes.__plain_params?
                path = __native__(:Routes, :path, script_name, parts, args)
                return path if path || args.empty?
              end

              # (a Hash at the end is options)
              last = args.last
              return if last.is_a?(Hash) || last.is_a?(ActionController::Parameters)
              __native__(:Routes, :path, script_name, parts, args.map { |arg| arg.to_param })
            end
          end
        end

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

      # Most requests are for a controller seen before, at a path with nothing to unescape. Their
      # route, parameters and controller are found from `env`, which is written once, and then
      # the request is made of it (3 us less than asking a request for each).
      alias_method :__rails_call, :call

      def call(env)
        # (a request class of one's own may read its path in another way)
        return __rails_call(env) unless request_class.equal?(ActionDispatch::Request)
        route, parameters = @set.enter(env)
        return __rails_call(env) unless route

        controller = __native__(:Memo, :get, :controller_class, [request_class, parameters[:controller]])
        return __rails_call(env) if controller == :__missing__ || controller.action_encoding_template(parameters[:action])

        matched = __native__(:Params, :matched, env, parameters, controller, route)
        return __rails_call(env) unless matched
        @router.__serve_matched(make_request(matched), route, {})
      end

      # Are a number and a string their own parameters (no `Integer#to_param` in the program)?
      def __plain_params? = @plain_params

      def finalize!
        return if @finalized
        @append.each { |blk| eval_block(blk) }
        @finalized = true
        @set.matcher
        @plain_params = [1, ""].all? { |x| x.method(:to_param).owner.equal?(Object) }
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
