# frozen_string_literal: true

# RuBEAM: Rails' file with the dispatch tables written out (it fills them from
# private_instance_methods at load time) and without the Graphviz visitor.
module ActionDispatch
  # :stopdoc:
  module Journey
    class Format
      ESCAPE_PATH    = ActiveSupport::Ractors.shareable_lambda { |value| Router::Utils.escape_path(value) }
      ESCAPE_SEGMENT = ActiveSupport::Ractors.shareable_lambda { |value| Router::Utils.escape_segment(value) }

      Parameter = Struct.new(:name, :escaper) do
        def escape(value); escaper.call value; end
      end

      def self.required_path(symbol)
        Parameter.new symbol, ESCAPE_PATH
      end

      def self.required_segment(symbol)
        Parameter.new symbol, ESCAPE_SEGMENT
      end

      def initialize(parts)
        @parts      = join_adjacent_literals(parts)
        @parameters = @parts.grep(Parameter)
      end

      def evaluate(hash)
        buffer = +""
        add_to(buffer, hash)
        buffer
      end

      # Appends this format's expansion to +buffer+ - or nothing at all when
      # a parameter is missing, which is how an optional group whose
      # parameter is absent drops out of the generated path. Building into a
      # shared buffer avoids the intermediate arrays and strings a
      # join-based evaluation allocates on every generated URL.
      protected def add_to(buffer, hash)
        return if @parameters.any? { |parameter| hash[parameter.name].nil? }

        @parts.each do |part|
          case part
          when String
            buffer << part
          when Journey::Format
            part.add_to(buffer, hash)
          else
            buffer << part.escape(hash[part.name])
          end
        end
      end

      # RuBEAM: the parts when only `names` are given, each parameter as its index in them
      # (an optional group that needs another is left out); nil when that can't be said.
      def __parts(names)
        parts = []
        @parts.each do |part|
          case part
          when String
            parts << part
          when Journey::Format
            return unless part.__needs_other?(names)
          else
            index = names.index(part.name)
            return unless index && part.escaper.equal?(ESCAPE_SEGMENT)
            parts << index
          end
        end
        parts
      end

      def __needs_other?(names) = @parameters.any? { |parameter| !names.include?(parameter.name) }

      private
        # Joins adjacent literals, so "/", "posts", "/" is appended as one "/posts/".
        def join_adjacent_literals(parts)
          parts.each_with_object([]) do |part, joined|
            if String === part && String === joined.last
              joined[-1] = -(joined.last + part)
            else
              joined << part
            end
          end
        end
    end

    module Visitors # :nodoc:
      class Visitor # :nodoc:
        DISPATCH_CACHE = { CAT: :visit_CAT, OR: :visit_OR, GROUP: :visit_GROUP, STAR: :visit_STAR, LITERAL: :visit_LITERAL,
          SYMBOL: :visit_SYMBOL, SLASH: :visit_SLASH, DOT: :visit_DOT }.freeze

        def accept(node)
          visit(node)
        end

        private
          def visit(node)
            send(DISPATCH_CACHE[node.type], node)
          end

          def binary(node)
            visit(node.left)
            visit(node.right)
          end
          def visit_CAT(n); binary(n); end

          def nary(node)
            node.children.each { |c| visit(c) }
          end
          def visit_OR(n); nary(n); end

          def unary(node)
            visit(node.left)
          end
          def visit_GROUP(n); unary(n); end
          def visit_STAR(n); unary(n); end

          def terminal(node); end
          def visit_LITERAL(n); terminal(n); end
          def visit_SYMBOL(n);  terminal(n); end
          def visit_SLASH(n);   terminal(n); end
          def visit_DOT(n);     terminal(n); end
      end

      class FunctionalVisitor # :nodoc:
        DISPATCH_CACHE = { CAT: :visit_CAT, OR: :visit_OR, GROUP: :visit_GROUP, STAR: :visit_STAR, LITERAL: :visit_LITERAL,
          SYMBOL: :visit_SYMBOL, SLASH: :visit_SLASH, DOT: :visit_DOT }.freeze

        def accept(node, seed)
          visit(node, seed)
        end

        def visit(node, seed)
          send(DISPATCH_CACHE[node.type], node, seed)
        end

        def binary(node, seed)
          visit(node.right, visit(node.left, seed))
        end
        def visit_CAT(n, seed); binary(n, seed); end

        def nary(node, seed)
          node.children.inject(seed) { |s, c| visit(c, s) }
        end
        def visit_OR(n, seed); nary(n, seed); end

        def unary(node, seed)
          visit(node.left, seed)
        end
        def visit_GROUP(n, seed); unary(n, seed); end
        def visit_STAR(n, seed); unary(n, seed); end

        def terminal(node, seed);   seed; end
        def visit_LITERAL(n, seed); terminal(n, seed); end
        def visit_SYMBOL(n, seed);  terminal(n, seed); end
        def visit_SLASH(n, seed);   terminal(n, seed); end
        def visit_DOT(n, seed);     terminal(n, seed); end
      end

      class FormatBuilder < Visitor # :nodoc:
        def accept(node); Journey::Format.new(super); end
        def terminal(node); [node.left]; end

        def binary(node)
          visit(node.left) + visit(node.right)
        end

        def visit_GROUP(n); [Journey::Format.new(unary(n))]; end

        def visit_STAR(n)
          [Journey::Format.required_path(n.left.to_sym)]
        end

        def visit_SYMBOL(n)
          [Journey::Format.required_segment(n.to_sym)]
        end
      end

      # Loop through the requirements AST.
      class Each < FunctionalVisitor # :nodoc:
        def visit(node, block)
          block.call(node)
          super
        end

        INSTANCE = new
      end

      class String # :nodoc:
        def accept(node, seed)
          case node.type
          when :DOT
            seed << node.left
          when :LITERAL
            seed << node.left
          when :SYMBOL
            seed << node.left
          when :SLASH
            seed << node.left
          when :CAT
            accept(node.right, accept(node.left, seed))
          when :STAR
            accept(node.left, seed)
          when :OR
            last_child = node.children.last
            node.children.each do |c|
              accept(c, seed)
              seed << "|" unless last_child == c
            end
            seed
          when :GROUP
            accept(node.left, seed << "(") << ")"
          else
            raise "Unknown node type: #{node.type}"
          end
        end

        INSTANCE = new
      end
    end
  end
  # :startdoc:
end
