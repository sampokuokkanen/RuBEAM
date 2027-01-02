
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

      # What all paths written here have in common (RuBEAM.Native.Routes.base); false when Rails makes them.
      # A view keeps it: rubeam/app_routes.rb
      def __path_base
        routes = _routes
        return false unless routes.__plain_paths?
        given = respond_to?(:default_url_options, true) && !default_url_options.empty?
        __native__(:Routes, :base, url_options, routes.relative_url_root || "", given, optimize_routes_generation?) || false
      end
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
          @plan = path && !custom && helper.__path_plan
        end

        def call_for(target, name, args)
          return @helper.call(target, args, @path) if @custom

          options = nil
          last = args.last
          unless last.nil? || last.is_a?(Integer) || last.is_a?(String)
            if last.is_a?(Hash)
              options = last
            elsif last.is_a?(ActionController::Parameters)
              options = last.to_h
            end
            args = args[0...-1] if options
          end

          if @plan && (base = target.__path_base)
            path = __native__(:Routes, :general, @plan, base, args, options)
            path = __with_params(base, args, options) if path.nil?
            # (from now on a view's compiled code asks the native itself: RuBEAM.Native.Routes.quick)
            at = __native__(:Routes, :unnoted, target, name)
            __native__(:Routes, :note, target, name, @plan, at) if at && __answers?(target, name)
            return path if path
          end
          @helper.call(target, name, args, options, @path ? PATH : UNKNOWN)
        end

        # does the view answer with this helper, and not with a method or a method_missing of its own that called super?
        def __answers?(target, name)
          klass = target.class
          !klass.method_defined?(name) && !klass.private_method_defined?(name) &&
            RouteHelpers.equal?(target.method(:method_missing).owner) && equal?(target._routes&.named_routes&.helper(name))
        end

        # (records, mostly: what their to_param gives)
        def __with_params(base, args, options)
          return if args.any? { |arg| arg.is_a?(Hash) || arg.is_a?(Array) }
          return if options && options.any? { |_, value| value.is_a?(Hash) || value.is_a?(Array) || value.is_a?(ActionController::Parameters) }
          __native__(:Routes, :general, @plan, base, args.map { |arg| arg.to_param }, options && options.transform_values { |value| value.to_param })
        end
      end

      class NamedRouteCollection
        include RuBEAM::Holder

        # A path made of strings, numbers and what to_param gives is written at once
        # (RuBEAM.Native.Routes.general). What else can change a path goes Rails' way.
        class UrlHelper
          def __path_plan
            return if @route.glob?
            template = @route.__path_template
            return unless template
            required = @route.required_parts
            tests = @route.path.requirements_for_missing_keys_check.slice(*required)
            __native__(:Routes, :plan, @segment_keys, required, @options, @route.scope_options.keys, template, tests, is_a?(OptimizedUrlHelper))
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
          __native__(:Routes, :redrawn)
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
            __native__(:Routes, :redrawn)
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

      # Can paths be written without asking Rails: is a number, a string and a symbol its own parameter (no
      # `Integer#to_param` in the program), is this set no engine's, and has it no default that's part of a path?
      def __plain_paths?
        @plain_params && @script_namer.nil? && (default_url_options.empty? || default_url_options.each_key.all? { |key| OF_HOST.include?(key) })
      end

      def default_url_options=(options)
        __native__(:Routes, :redrawn)
        @default_url_options = options
      end

      OF_HOST = [:host, :protocol, :port, :subdomain, :domain, :tld_length, :only_path].freeze

      def finalize!
        return if @finalized
        @append.each { |blk| eval_block(blk) }
        @finalized = true
        @set.matcher
        @plain_params = [1, ""].all? { |x| x.method(:to_param).owner.equal?(Object) } && __own_symbols?
        @formatter.eager_load!
        __native__(:Holder, :publish, self)
        nil
      end

      # (a program's Symbol#to_param changes some of them)
      def __own_symbols? = [:a, :a_b, :aB, :"a b"].all? { |x| x.to_param == x.name }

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
