# Corundum: `each(&method(:<<))` hands each initializer to a Method object,
# which holds a copy of the collection: the copy got them, the collection
# stayed empty. A block that calls `self << i` changes the collection itself.
module Rails
  module Initializable
    class Collection
      def push(*initializers)
        initializers.each { |i| self << i }
        self
      end

      alias_method(:append, :push)

      def concat(*initializer_collections)
        initializer_collections.each do |initializers|
          initializers.each { |i| self << i }
        end
        self
      end
    end
  end
end
