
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
