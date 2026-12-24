
# Corundum: the compiler turns `Post.where(id: x).order(:id).to_a` into a call
# of __kept_query with the chain in a block (Corundum.KeptQueries). Its
# statement is kept as find's are, in the statement cache of the model's schema
# context, and later runs only bind the values.
module ActiveRecord
  module Querying
    def __kept_query(key, columns, values)
      return yield(values).to_a unless __keepable?(columns, values)

      with_connection do |connection|
        statement = schema_context.find_by_statement_cache[connection.prepared_statements].compute_if_absent(key) do
          # (a model's own `def self.where` may answer differently each time)
          if [:where, :order, :limit, :all].all? { |m| ActiveRecord::Base.method(m).owner == method(m).owner }
            StatementCache.create(connection) { |params| yield(values.map { params.bind }) }
          else
            :as_written
          end
        end
        statement == :as_written ? yield(values).to_a : statement.execute(values, connection)
      end
    end

    private
      # Whether the SQL follows from the key alone, by the rules of
      # Core::ClassMethods#find_by. Values are those that stay one `= ?`: nil,
      # arrays, ranges, relations and records write other SQL.
      def __keepable?(columns, values)
        return false if scope_attributes? || deterministic_encrypted_attributes&.any?

        values.all? { |v| Integer === v || String === v || Symbol === v || true == v || false == v } &&
          columns.all? { |c| columns_hash.key?(c) && !reflect_on_aggregation(c) }
      end
  end
end

# a chain written the same way on something that isn't a model
class Object
  def __kept_query(_key, _columns, values) = yield(values).to_a
end

# Corundum: a load with no block, no inheritance column and no find or
# initialize callbacks builds its records in one native call
# (Corundum.Native.Record.build_rows): each is the class's template with a copy
# of the first row's attribute set, holding its own row. What Rails does for
# each row (the callback checks and the template's key in the patch of
# instantiate_instance_of, the attribute set's initialize) is done once a load.
module ActiveRecord
  module Querying
    alias_method :__rails_load_from_sql, :_load_from_sql

    def _load_from_sql(result_set, &block) # :nodoc:
      if block || result_set.empty? || result_set.includes_column?(inheritance_column) ||
          !_find_callbacks.empty? || !_initialize_callbacks.empty?
        return __rails_load_from_sql(result_set, &block)
      end

      payload = { record_count: result_set.length, class_name: name }
      ActiveSupport::Notifications.instrumenter.instrument("instantiation.active_record", payload) do
        builder = attributes_builder
        rows, indexes = result_set.__corundum_laid_out(builder.indexes)
        key = [primary_key, strict_loading_by_default, strict_loading_mode]
        __native__(:Record, :build_rows, self, key, rows, builder.build_from_row(rows[0], indexes)) ||
          rows.map { |row| instantiate_instance_of(self, row, indexes) }
      end
    end
  end

  class Result
    def __corundum_laid_out(column_map) # :nodoc:
      layout = RowLayout.new(@columns, column_map, @column_types)
      [layout.__corundum_as_is? ? @rows : @rows.map { |row| layout.build(row) }, layout.indexes]
    end

    class RowLayout
      def __corundum_as_is? = @shuffle_lut.nil? # :nodoc:
    end
  end
end
