# RuBEAM: `config.middleware.use X` in an initializer adds to the application's
# one list, reached through config: not to a copy of it.
#
# Each operation is a lambda that changes the stack it's called with. That's its
# own copy, so it returns the stack, for the next one.
module Rails
  module Configuration
    class MiddlewareStackProxy
      include RuBEAM::Holder

      def insert_before(...)
        @operations << -> middleware { middleware.insert_before(...); middleware }
      end
      alias :insert :insert_before

      def insert_after(...)
        @operations << -> middleware { middleware.insert_after(...); middleware }
      end

      def swap(...)
        @operations << -> middleware { middleware.swap(...); middleware }
      end

      def use(...)
        @operations << -> middleware { middleware.use(...); middleware }
      end

      def delete(...)
        @delete_operations << -> middleware { middleware.delete(...); middleware }
      end

      def move_before(...)
        @delete_operations << -> middleware { middleware.move_before(...); middleware }
      end
      alias :move :move_before

      def move_after(...)
        @delete_operations << -> middleware { middleware.move_after(...); middleware }
      end

      def unshift(...)
        @operations << -> middleware { middleware.unshift(...); middleware }
      end

      def merge_into(other)
        (@operations + @delete_operations).each { |operation| other = operation.call(other) }
        other
      end
    end
  end
end
