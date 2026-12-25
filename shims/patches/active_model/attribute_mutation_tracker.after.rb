# Corundum: only the attributes that may have changed are asked (see
# attribute_set.after.rb)
module ActiveModel
  class AttributeMutationTracker
    private
      def attr_names
        set = attributes
        set.is_a?(LazyIndexedAttributeSet) ? set.__touched_names(@forced_changes) : set.keys
      end
  end
end
