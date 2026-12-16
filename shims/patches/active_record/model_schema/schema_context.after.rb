
# Corundum: in Ruby the context holds a cell which load_schema! fills, and the
# table being built is one object that the model's hooks read while it's filled
# in. Here the finished table is the model's class-level state (see
# ModelSchema::ClassMethods#loaded_mapped_table), and the one being built is
# handed back (yielded) after each step, for what the next step reads.
module ActiveRecord
  module ModelSchema
    class SchemaContext
      def loaded_mapped_table = model_class.loaded_mapped_table

      def load_schema!
        unless table_name
          raise ActiveRecord::TableNotSpecified, "#{model_class} has no table configured. Set one with #{model_class}.table_name="
        end

        table = MappedTable.new(self)
        yield table
        table.resolve_primary_key(self)
        yield table
        table.resolve_model_hooks(self)
        yield table
        table.attributes = Attributes.new(table, build_default_attributes)
        yield table
        model_class.include(AttributeMethods::CompositePrimaryKey) if table.primary_key_definition.composite?
        table
      end

      def ractor_attributes = mapped_table.attributes

      private
        # (a model's own `def self.primary_key`; Active Record's is Base's)
        def overridden_primary_key?(model)
          model.method(:primary_key).owner.to_s != "#<Class:ActiveRecord::Base>"
        end
    end

    class SchemaContext
      class MappedTable
        def resolve_primary_key(context)
          @_primary_key_definition = context.resolve_primary_key_definition
          @_primary_key = @_primary_key_definition.name
          @primary_key_definition = @_primary_key_definition
        end
      end
    end
  end
end
