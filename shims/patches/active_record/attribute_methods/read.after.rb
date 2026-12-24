# Corundum: a generated reader (`def title = _read_attribute_at!(1)`) reads its
# slot natively when the column's type casts plainly (Corundum.Native.Record.value_at):
# Rails' fetch_value_at! caches the cast value in the attribute set, a change
# to the set that went back into the record on every first read.
module ActiveRecord
  module AttributeMethods
    module Read
      alias_method :__rails_read_attribute_at!, :_read_attribute_at!

      def _read_attribute_at!(index) # :nodoc:
        value = __native__(:Record, :value_at, @attributes, index)
        :__corundum_fallback__ == value ? __rails_read_attribute_at!(index) : value
      end

      # (and a read by name, as `id` and `[]` do: the same, its slot found in
      # the set's indexes)
      alias_method :__rails_read_attribute, :_read_attribute

      def _read_attribute(attr_name) # :nodoc:
        value = __native__(:Record, :value_named, @attributes, attr_name)
        :__corundum_fallback__ == value ? __rails_read_attribute(attr_name) : value
      end
    end
  end
end
