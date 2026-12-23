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
            sql = intent.processed_sql
            if !intent.batch && !intent.prepare && !intent.has_binds? && __native__(:SQLite, :command, raw_connection.__handle, sql)
              affected_rows = 0
              result = ActiveRecord::Result.empty(affected_rows: 0)
              ran = true
            elsif !intent.batch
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

# Corundum: see select_all in abstract/database_statements.after.rb. The events,
# their payload and the errors are Rails'.
module ActiveRecord
  module ConnectionAdapters
    module SQLite3
      module DatabaseStatements
        def __direct_select(arel, name, binds, preparable, allow_retry)
          return nil unless prepared_statements && @raw_connection && !@needs_reconnect && !@raw_connection.closed?
          return nil if ActiveRecord.query_transformers&.any? || ActiveRecord.db_warnings_action || ActiveRecord.shuffle_unordered_selects

          if arel.is_a?(String)
            sql = arel
            # (a write with RETURNING comes here too)
            return nil unless sql.start_with?("SELECT")
          elsif arel.is_a?(Arel::SelectManager)
            sql, binds, preparable, allow_retry = __select_sql(arel, binds, preparable, allow_retry)
          else
            return nil
          end

          casted = binds.empty? ? binds : type_casted_binds(binds)
          in_transaction = open_transactions > 0
          materialize_transactions if in_transaction

          payload = {
            sql: sql, name: name, binds: binds, type_casted_binds: casted, async: false, allow_retry: allow_retry,
            connection: self, transaction: current_transaction.user_transaction.presence, affected_rows: 0, row_count: 0
          }
          result = nil
          begin
            instrumenter.instrument("sql.active_record", payload) do |pl|
              result = __run_select(sql, binds, casted, preparable)
              pl[:row_count] = result.length
            end
          ensure
            dirty_current_transaction if in_transaction
          end
          result
        rescue ::RangeError
          # (a value the column can't hold: no row has it)
          ActiveRecord::Result.empty
        end

        private
          # SQL without bound values is kept by its tree, as QueryIntent keeps it
          def __select_sql(arel, binds, preparable, allow_retry)
            key = [self.class, true, preparable, allow_retry, arel] if binds.empty?
            found = key ? __native__(:Memo, :get, :sql, key) : :__missing__
            if found != :__missing__
              sql, preparable, allow_retry = found
              return [sql, binds, preparable, allow_retry]
            end

            sql, binds, preparable, allow_retry = to_sql_and_binds(arel, binds, preparable, allow_retry)
            __native__(:Memo, :put, :sql, key, [sql, preparable, allow_retry]) if key && binds.empty?
            [sql, binds, preparable, allow_retry]
          end

          def __run_select(sql, binds, casted, keep)
            stmt = @statements[sql] if keep
            unless stmt
              stmt = @raw_connection.prepare(sql)
              # (its memo of the types is made before it's stored: what's read
              # from @statements is a copy, whose memo would be lost)
              stmt.types
              @statements[sql] = stmt if keep
            end
            begin
              ran = __native__(:SQLite, :run, @raw_connection.__handle, stmt.__stmt, casted, sql)
              if ran
                cols, rows, _ = ran
              else
                # (a bind the native doesn't take, such as a Blob)
                stmt.reset!
                stmt.bind_params(casted)
                cols, rows = stmt.columns, stmt.to_a
              end
              map = type_map
              declared = stmt.types
              types = declared.none? ? Array.new(declared.size, map.lookup(nil)) : declared.map { |t| map.lookup(t) }
              result = ActiveRecord::Result.new(cols, rows, types, affected_rows: 0)
            ensure
              stmt.close unless keep
            end
            verified!
            result
          rescue ::RangeError
            raise
          rescue => error
            translated = translate_exception_class(error, sql, binds)
            invalidate_transaction(translated)
            downgrade_connection_after_error(translated)
            raise translated
          end
      end
    end
  end
end
