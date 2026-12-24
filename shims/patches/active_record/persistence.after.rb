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

# Corundum: a create's INSERT goes to the adapter without an Arel tree and a
# QueryIntent, when it can (see __direct_insert in sqlite3/database_statements)
module ActiveRecord
  module Persistence
    module ClassMethods
      alias_method :__rails_insert_record, :_insert_record

      def _insert_record(connection, values, returning)
        if connection.respond_to?(:__direct_insert) && !prefetch_primary_key?
          row = connection.__direct_insert(arel_table, values, "#{self} Create", returning)
          return row if row
        end
        __rails_insert_record(connection, values, returning)
      end
    end
  end
end
