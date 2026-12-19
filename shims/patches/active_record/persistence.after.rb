# Corundum: a record built from a query result is its class's template (what
# init_with_attributes sets, all of it from the class) with its own attributes:
# see Corundum.Native.Record. Building each one through init_with_attributes
# (eleven init_internals levels, two callback runs) took 4 µs a record.
module ActiveRecord
  module Persistence
    module ClassMethods
      private
        alias_method :__rails_instantiate_instance_of, :instantiate_instance_of

        def instantiate_instance_of(klass, row, indexes, &block)
          # (after_find and after_initialize callbacks run per record, and may
          # change it)
          return __rails_instantiate_instance_of(klass, row, indexes, &block) if block || !klass._find_callbacks.empty? || !klass._initialize_callbacks.empty?

          key = [klass.primary_key, klass.strict_loading_by_default, klass.strict_loading_mode]
          attributes = klass.attributes_builder.build_from_row(row, indexes)
          __native__(:Record, :build, klass, key, attributes) ||
            __native__(:Record, :keep, klass.allocate.init_with_attributes(attributes), key)
        end
    end
  end
end
