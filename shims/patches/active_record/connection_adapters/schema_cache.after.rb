
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class SchemaReflection
      include Corundum::Holder
    end
    class SchemaCache
      include Corundum::Holder
    end
  end
end

# Each request is a process with a schema cache of its own, so what one has asked
# the database is kept for the others too (Corundum.Native.Memo), by pool.
# Clearing a cache starts a new generation, which nothing older is read from; a
# process keeps what it has read, for the rest of its request.
module ActiveRecord
  module ConnectionAdapters
    class BoundSchemaReflection
      def clear!
        SchemaCache.new_generation(@pool)
        @schema_reflection.clear!
      end

      # (here: Rails returns early when this process has read nothing yet)
      def clear_data_source_cache!(name)
        SchemaCache.new_generation(@pool)
        @schema_reflection.clear_data_source_cache!(@pool, name)
      end
    end

    class SchemaCache
      def self.new_generation(pool)
        __native__(:Pool, :reg_put, [:schema_generation, pool.key], __native__(:Pool, :token)) if pool.respond_to?(:key)
        nil
      end

      def self.shared(pool, kind, name)
        return yield unless pool.respond_to?(:key)
        # (the generation before the question: a change meanwhile starts another)
        key = [pool.key, __native__(:Pool, :reg_get, [:schema_generation, pool.key]), kind, name]
        found = __native__(:Memo, :get, :schema, key)
        return found if found != :__missing__
        found = yield
        __native__(:Memo, :put, :schema, key, found) unless found.nil?
        found
      end

      def primary_keys(pool, table_name)
        return @primary_keys[table_name] if @primary_keys.key?(table_name)
        return unless data_source_exists?(pool, table_name)
        # (in an array: a table may have none, which is worth keeping too)
        @primary_keys[table_name] = SchemaCache.shared(pool, :primary_keys, table_name) { [pool.with_connection { |c| c.primary_key(table_name) }] }[0]
      end

      def data_source_exists?(pool, name)
        return if ignored_table?(name)
        if @data_sources.empty?
          SchemaCache.shared(pool, :data_sources, nil) { tables_to_cache(pool) }.each { |source| @data_sources[source] = true }
        end
        return @data_sources[name] if @data_sources.key?(name)
        @data_sources[name] = SchemaCache.shared(pool, :data_source, name) { pool.with_connection { |c| c.data_source_exists?(name) } }
      end

      def columns(pool, table_name)
        if ignored_table?(table_name)
          raise ActiveRecord::StatementInvalid.new("Table '#{table_name}' doesn't exist", connection_pool: pool)
        end
        return @columns[table_name] if @columns.key?(table_name)
        @columns[table_name] = SchemaCache.shared(pool, :columns, table_name) { pool.with_connection { |c| c.columns(table_name) } }
      end

      def indexes(pool, table_name)
        return @indexes[table_name] if @indexes.key?(table_name)
        return [] unless data_source_exists?(pool, table_name)
        @indexes[table_name] = SchemaCache.shared(pool, :indexes, table_name) { pool.with_connection { |c| c.indexes(table_name) } }
      end
    end
  end
end
