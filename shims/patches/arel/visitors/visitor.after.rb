
# Corundum: Arel keeps node class -> visit method in a Hash shared by every
# visitor of a class, filled in as it goes and corrected by a `rescue
# NoMethodError; retry`. Here each visitor class has its own table (class-level
# state, seen by every process), holding the method that really exists.
module Arel
  module Visitors
    class Visitor
      def initialize
      end

      def self.__visit_method(visitor, klass)
        table = @__visit_methods || {}
        return table[klass.name] if table.key?(klass.name)

        found = klass.ancestors.map { |k| "visit_#{(k.name || "").gsub("::", "_")}" }.find { |m| visitor.respond_to?(m, true) }
        raise(TypeError, "Cannot visit #{klass}") unless found
        @__visit_methods = (@__visit_methods || {}).merge(klass.name => found)
        found
      end

      private
        def visit(object, collector = nil)
          name = self.class.__visit_method(self, object.class)
          if collector
            send name, object, collector
          else
            send name, object
          end
        end
    end
  end
end
