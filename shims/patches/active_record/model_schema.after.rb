
# Corundum: the table being loaded is kept by the process loading it; others
# see the model's table once it's complete (or load it too, with the same result).
module ActiveRecord
  module ModelSchema
    module ClassMethods
      def load_schema_context(context) # :nodoc:
        if table = context.loaded_mapped_table
          return table
        end

        loading = Thread.current[:__ar_schema_loading] || {}
        return loading[name] if loading.key?(name)

        begin
          Thread.current[:__ar_schema_loading] = loading.merge(name => nil)
          table = context.load_schema! do |partial|
            Thread.current[:__ar_schema_loading] = (Thread.current[:__ar_schema_loading] || {}).merge(name => partial)
          end
          unless @schema_hooks_loaded
            load_schema!
            @schema_hooks_loaded = true
          end
          @loaded_mapped_table = table
          table
        rescue
          reload_schema_from_cache
          raise
        ensure
          Thread.current[:__ar_schema_loading] = (Thread.current[:__ar_schema_loading] || {}).except(name)
        end
      end
    end
  end
end

# Corundum: the statements find and find_by keep hold the columns' types. Rails
# finds them by the schema context, the object itself, and a new one has none.
# Here a new one equals the last, and found its statements: after a column's type
# changed, values went to the database as the old type.
module ActiveRecord
  module ModelSchema
    module ClassMethods
      private
        alias_method :__rails_reload_schema_contexts_from_cache, :reload_schema_contexts_from_cache

        def reload_schema_contexts_from_cache
          __rails_reload_schema_contexts_from_cache
          initialize_find_by_cache unless self == Base
          # (they hold their route, made of the primary key)
          clear_reflections_cache
        end
    end
  end
end
