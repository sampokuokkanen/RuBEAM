# RuBEAM: a record built from a query result is its class's template (what
# init_with_attributes sets, all of it from the class) with its own attributes:
# see RuBEAM.Native.Record. Building each one through init_with_attributes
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

# RuBEAM: a record's INSERT, UPDATE and DELETE go to the adapter without an
# Arel tree and a QueryIntent, when they can (see __direct_insert and
# __direct_change in sqlite3/database_statements)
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

      alias_method :__rails_update_record, :_update_record
      alias_method :__rails_delete_record, :_delete_record

      def _update_record(values, constraints)
        (__plain_change? && !values.empty? && __change_record(values, constraints, "#{self} Update")) || __rails_update_record(values, constraints)
      end

      def _delete_record(constraints)
        (__plain_change? && __change_record(nil, constraints, "#{self} Destroy")) || __rails_delete_record(constraints)
      end

      # (a scope for every query adds its own conditions)
      def __plain_change? = !default_scopes?(all_queries: true) && !global_current_scope

      def __change_record(values, constraints, name)
        return nil unless constraints.all? { |_, value| value.instance_of?(Integer) || value.instance_of?(String) }

        table = arel_table
        with_connection do |connection|
          next nil unless connection.respond_to?(:__direct_change)
          binds = constraints.map { |column, value| predicate_builder.build_bind_attribute(table[column], value) }
          next nil unless binds.all?(Relation::QueryAttribute)
          connection.__direct_change(table, values, binds, name)
        end
      end
    end
  end
end

# RuBEAM: a record that a class keeps can't be changed by a thread (RuBEAM.Kept), which
# would show in `delete` once its row is gone
module ActiveRecord
  module Persistence
    alias_method :__rails_delete, :delete

    def delete
      __native__(:Kept, :changeable, self)
      __rails_delete
    end

    alias_method :__rails_reload, :reload

    # (also when it would load what's there)
    def reload(options = nil)
      __native__(:Kept, :changeable, self)
      __rails_reload(options)
      # (the owner it was loaded through: associations/association.after.rb)
      @__inverse = nil
      self
    end

    alias_method :__rails_becomes, :becomes

    def becomes(klass)
      association_cache if @__inverse
      __rails_becomes(klass)
    end

    private
      alias_method :__rails_strict_loaded_associations, :strict_loaded_associations

      def strict_loaded_associations
        association_cache if @__inverse
        __rails_strict_loaded_associations
      end
  end
end
