
# Corundum: the statement with its RETURNING clause goes back into the intent;
# in Ruby the intent holds the same manager.
module ActiveRecord
  module ConnectionAdapters
    module DatabaseStatements
      private
        def apply_returning_to!(intent, returning)
          return unless supports_insert_returning?

          arel_or_sql = intent.arel.is_a?(Arel::InsertManager) ? intent.arel : intent.raw_sql

          returning ||= primary_key_for_insert(arel_or_sql)
          returning = Array(returning)
          return if returning.empty?

          if arel_or_sql.is_a?(String)
            returning_statement = returning.map { |c| quote_column_name(c) }.join(", ")
            intent.raw_sql = "#{arel_or_sql} RETURNING #{returning_statement}"
          else
            intent.arel = arel_or_sql.returning(returning.map { |column| Arel.sql(quote_column_name(column)) })
          end
        end
    end
  end
end
