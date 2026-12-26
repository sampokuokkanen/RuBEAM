
# RuBEAM: Arel keeps node class -> visit method in a Hash shared by every
# visitor of a class, filled in as it goes and corrected by a `rescue
# NoMethodError; retry`. Here one map that every process sees holds the method
# that really exists, by visitor class and node class. (Each entry is written
# once: as a Hash in class-level state, requests arriving together replaced it
# hundreds of times, and each time the VM scans every process.)
module Arel
  module Visitors
    class Visitor
      def initialize
      end

      VISIT_METHODS = Concurrent::Map.new

      def self.__visit_method(visitor, klass)
        key = [name, klass.name]
        found = VISIT_METHODS[key]
        return found if found

        found = klass.ancestors.map { |k| "visit_#{(k.name || "").gsub("::", "_")}" }.find { |m| visitor.respond_to?(m, true) }
        raise(TypeError, "Cannot visit #{klass}") unless found
        VISIT_METHODS.put_if_absent(key, found)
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
