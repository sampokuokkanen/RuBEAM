
# RuBEAM: the routes are compiled to pattern-matching clauses, as Phoenix
# compiles its router (see RuBEAM.Native.Routes), instead of an automaton.
require "rubeam/holder"

module ActionDispatch
  module Journey
    class Routes
      include RuBEAM::Holder

      def initialize(routes = [])
        @routes = routes
        @matcher = nil
        @entries = nil
        @names_head = nil
      end

      def add_route(name, mapping)
        route = mapping.make_route name, routes.length
        route.eager_load!
        @routes << route
        @matcher = nil
        route
      end

      def clear
        @routes = []
        @matcher = nil
      end

      # the compiled module
      def matcher
        unless @matcher
          @names_head = routes.any? { |r| r.via_verbs&.include?("HEAD") }
          @table = __native__(:Routes, :table, routes)
          @entries = __native__(:Routes, :entries, routes.map { |r| r.__plain? && __native__(:View, :all_valid, r.defaults) ? [r, r.defaults] : nil })
          @matcher = __native__(:Routes, :compile, clause_specs)
        end
        @matcher
      end

      # [route, path parameters] for a request nothing else has to be asked of, or nil
      def enter(env)
        m = matcher
        __native__(:Routes, :enter, m, @entries, env)
      end

      def names_head? = (matcher; @names_head)
      def clause_specs = routes.map { |r| [r.via_verbs, parts_of(r.path.spec, r.path.requirements), r.path.anchored] }
      def clause_source = __native__(:Routes, :source, clause_specs)

      # [route, params | nil] from index `from` on (see Native.Routes.find)
      def find(verb, path, from)
        m = matcher
        __native__(:Routes, :find_route, m, @table, verb, path, from)
      end

      def simulator = matcher
      def static_exact_map = {}
      def anchored_routes = routes.select { |r| r.path.anchored }
      def custom_routes = []
      def ast = Nodes::Or.new(routes.map(&:ast))

      private
        def parts_of(node, requirements)
          case node.type
          when :CAT then parts_of(node.left, requirements) + parts_of(node.right, requirements)
          when :SLASH then [["/"]]
          when :DOT then [["dot"]]
          when :LITERAL then [["lit", node.left]]
          when :SYMBOL then [["sym", node.name, requirements[node.to_sym]]]
          when :STAR then [["star", node.name]]
          when :GROUP then [["group", parts_of(node.left, requirements)]]
          else [["other"]]
          end
        end
    end
  end
end
