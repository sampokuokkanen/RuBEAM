# Corundum: a statement runs in one native call (Corundum.Native.SQLite.run):
# reset, binds, every row and the changed-row count. Rails' own steps here are
# about eight NIF calls, each on a dirty scheduler, and total_changes is asked
# twice even for a SELECT; that was 40 of a find's 144 µs. Batches, and binds
# the native doesn't take (a Blob, named binds), run Rails' code.
module ActiveRecord
  module ConnectionAdapters
    module SQLite3
      module DatabaseStatements
        private
          alias_method :__rails_perform_query, :perform_query

          def perform_query(raw_connection, intent)
            ran = nil
            unless intent.batch
              sql = intent.processed_sql
              stmt = if intent.prepare
                @statements[sql] ||= raw_connection.prepare(sql)
              else
                raw_connection.prepare(sql)
              end
              begin
                binds = intent.has_binds? ? intent.type_casted_binds : []
                ran = __native__(:SQLite, :run, raw_connection.__handle, stmt.__stmt, binds, sql)
                if ran
                  cols, rows, affected_rows = ran
                  result = if cols.empty?
                    ActiveRecord::Result.empty(affected_rows: affected_rows)
                  else
                    result_type_map = type_map
                    ActiveRecord::Result.new(cols, rows, stmt.types.map { |t| result_type_map.lookup(t) }, affected_rows: affected_rows)
                  end
                end
              ensure
                stmt.close unless intent.prepare
              end
            end
            return __rails_perform_query(raw_connection, intent) unless ran
            verified!

            intent.notification_payload[:affected_rows] = affected_rows
            intent.notification_payload[:row_count] = result&.length || 0
            result
          end
      end
    end
  end
end
