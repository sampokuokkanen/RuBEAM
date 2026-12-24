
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

# Corundum: SQL from an Arel tree is built natively (Corundum::Native::Arel)
# when the visitor is SQLite's own and statements are prepared: Rails' visitor
# took 40 µs of a 300 µs query here. The native knows the common nodes and
# answers :fallback for the rest, and for a bind that is nil or unboundable
# (Rails' visitor writes IS NULL or 1=0 for those), so Rails' visitor does it.
# Without prepared statements (`to_sql` always) the binds' values go in quoted.
module ActiveRecord
  module ConnectionAdapters
    module DatabaseStatements
      alias_method :__rails_to_sql_and_binds, :to_sql_and_binds

      def to_sql_and_binds(arel_or_sql, binds = [], preparable = nil, allow_retry = false) # :nodoc:
        if binds.empty? && visitor.instance_of?(Arel::Visitors::SQLite)
          node = arel_or_sql.respond_to?(:ast) ? arel_or_sql.ast : arel_or_sql
          found = __native__(:Arel, prepared_statements ? :compile : :compile_parts, node)
          if found == :fallback
            # (Rails' visitor, below)
          elsif !prepared_statements
            parts, found_binds, retryable = found
            if found_binds.none? { |b| b.nil? || (b.respond_to?(:unboundable?) && b.unboundable?) }
              quoted = found_binds.map { |b| quote(b.respond_to?(:value_for_database) ? b.value_for_database : b) }
              return [__native__(:Arel, :fill, parts, quoted).freeze, binds, preparable, retryable]
            end
          else
            sql, found_binds, found_preparable, retryable = found
            if found_binds.length <= bind_params_length && found_binds.none? { |b| b.nil? || (b.respond_to?(:unboundable?) && b.unboundable?) }
              return [sql.freeze, found_binds, found_preparable, retryable]
            end
          end
        end
        __rails_to_sql_and_binds(arel_or_sql, binds, preparable, allow_retry)
      end
    end
  end
end

# Corundum: the handle was given the payload when the query started, and the
# adapter fills in the intent's (affected_rows, row_count, an exception) after:
# in Ruby they are one Hash, here they are two values. The handle finishes
# with the intent's.
module ActiveRecord
  module ConnectionAdapters
    module DatabaseStatements
      def finish_intent_log(intent, exception: nil) # :nodoc:
        handle = intent.log_handle
        return unless handle

        intent.log_handle = nil
        @unfinalized_intents.delete(intent)

        payload = intent.notification_payload
        if exception
          payload[:exception] = [exception.class.name, exception.message]
          payload[:exception_object] = exception
        end
        handle.payload = payload if handle.respond_to?(:payload=)

        handle.finish
      end
    end
  end
end

# Corundum: a read on an open connection skips the QueryIntent. Rails makes one
# per query (30 instance variables), with a log handle, a retry budget and
# checks for async, batches and reconnecting, to run one prepared statement: 79
# of a find's 127 µs. The adapter answers nil for what it doesn't take, and
# Rails' code runs that. Below the query cache, so a miss there is direct too.
module ActiveRecord
  module ConnectionAdapters
    module DatabaseStatements
      alias_method :__rails_select_all, :select_all

      def select_all(arel, name = nil, binds = [], preparable: nil, async: false, allow_retry: false)
        unless async
          arel = arel_from_relation(arel)
          result = __direct_select(arel, name, binds, preparable, allow_retry)
          return result if result
        end
        __rails_select_all(arel, name, binds, preparable: preparable, async: async, allow_retry: allow_retry)
      end

      def __direct_select(_arel, _name, _binds, _preparable, _allow_retry) = nil
    end
  end
end
