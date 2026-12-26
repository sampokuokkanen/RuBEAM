# RuBEAM: `each(&method(:<<))` hands each initializer to a Method object,
# which holds a copy of the collection: the copy got them, the collection
# stayed empty. A block that calls `self << i` changes the collection itself.
#
# And the initializers run in two parts, with the application's files between
# them (RuBEAM.Loader): Rails loads those as its code first names them, which
# is after the initializers of config/ and before the :run_prepare_callbacks one.
module Rails
  module Initializable
    def run_initializers_before(name, *args)
      @initializers_left = []
      initializers.tsort_each { |initializer| @initializers_left << initializer }

      while (initializer = @initializers_left.first) && initializer.name != name
        @initializers_left.shift
        initializer.run(*args) if initializer.belongs_to?(:default)
      end
    end

    def run_initializers(group = :default, *args)
      return if instance_variable_defined?(:@ran)
      left = @initializers_left
      if left
        left.each { |initializer| initializer.run(*args) if initializer.belongs_to?(group) }
      else
        initializers.tsort_each { |initializer| initializer.run(*args) if initializer.belongs_to?(group) }
      end
      @ran = true
    end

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
