
# Corundum: its cache is shared (see Corundum::Holder), and the tree of required
# defaults is built by value (Rails fills nested hashes through references).
require "corundum/holder"

module ActionDispatch
  module Journey
    class Formatter
      include Corundum::Holder

      private
        def build_cache
          root = { ___routes: [] }
          routes.routes.each_with_index do |route, i|
            bucket = route.dispatcher? ? :___routes : :___non_dispatchers
            root = with_leaf(root, route.required_defaults.to_a, bucket, [i, route])
          end
          root
        end

        def with_leaf(tree, tuples, bucket, entry)
          return tree.merge(bucket => (tree[bucket] || []) + [entry]) if tuples.empty?

          tuple = tuples.first
          tree.merge(tuple => with_leaf(tree[tuple] || {}, tuples.drop(1), bucket, entry))
        end
    end
  end
end
