# RuBEAM: a statement runs in one native call (RuBEAM.Native.SQLite.run):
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

# RuBEAM: see select_all in abstract/database_statements.after.rb. The events,
# their payload and the errors are Rails'.
module ActiveRecord
  module ConnectionAdapters
    module SQLite3
      module DatabaseStatements
        # Can a statement skip QueryIntent: connected, and nothing set that looks
        # at every query on its way?
        def __direct?
          prepared_statements && @raw_connection && !@needs_reconnect && !@raw_connection.closed? &&
            !ActiveRecord.query_transformers&.any? && !ActiveRecord.db_warnings_action
        end

        def __direct_select(arel, name, binds, preparable, allow_retry)
          return nil if !__direct? || ActiveRecord.shuffle_unordered_selects

          if arel.is_a?(String)
            sql = arel
            # (a write with RETURNING comes here too)
            return nil unless sql.start_with?("SELECT")
          elsif arel.is_a?(Arel::SelectManager)
            sql, binds, preparable, allow_retry = __select_sql(arel, binds, preparable, allow_retry)
          else
            return nil
          end

          casted = binds.empty? ? binds : __native__(:Record, :casted_binds, binds) || __casted_or_nil(binds)
          # (a value the column can't hold: no row has it)
          return ActiveRecord::Result.empty unless casted

          in_transaction = open_transactions > 0
          materialize_transactions if in_transaction

          payload = {
            sql: sql, name: name, binds: binds, type_casted_binds: casted, async: false, allow_retry: allow_retry,
            connection: self, transaction: (current_transaction.user_transaction.presence if in_transaction), affected_rows: 0, row_count: 0
          }
          instrumenter = self.instrumenter
          open = instrumenter.__rubeam_open("sql.active_record", payload)
          return __instrumented_select(payload, sql, binds, casted, preparable, in_transaction) unless open

          # (`instrument` without its block, and one `ensure` for all: 4 µs)
          result = nil
          begin
            result = __run_select(sql, binds, casted, preparable)
            payload[:row_count] = result.length
          rescue Exception => e
            payload[:exception] = [e.class.name, e.message]
            payload[:exception_object] = e
            raise e unless ::RangeError === e
            result = ActiveRecord::Result.empty
          ensure
            instrumenter.__rubeam_close(open, "sql.active_record", payload)
            dirty_current_transaction if in_transaction
          end
          result
        end

        def __casted_or_nil(binds)
          type_casted_binds(binds)
        rescue ::RangeError
          nil
        end

        # (for a subscriber that needs a Handle)
        def __instrumented_select(payload, sql, binds, casted, preparable, in_transaction)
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
          ActiveRecord::Result.empty
        end

        # A new record's INSERT: what RETURNING gave, or nil when Rails' own way
        # has to do it. `values` are the record's attributes by column. The SQL
        # follows from the table and the names, so Rails builds it once for each.
        def __direct_insert(table, values, name, returning)
          return nil if values.empty? || !returning.is_a?(Array) || returning.empty? || values.size > bind_params_length
          return nil if !__direct? || preventing_writes?
          binds = values.values
          return nil unless binds.all?(ActiveModel::Attribute)

          key = [self.class, table.name, values.keys, returning]
          sql = __native__(:Memo, :get, :insert, key)
          if :__missing__ == sql
            manager = Arel::InsertManager.new(table)
            manager.insert(values.transform_keys { |column| table[column] })
            manager.returning(returning.map { |column| Arel.sql(quote_column_name(column)) })
            sql, bound = to_sql_and_binds(manager)
            # (only as long as the values are bound as they are here)
            return nil unless bound == binds
            __native__(:Memo, :put, :insert, key, sql)
          end

          __direct_write(sql, name, binds, true, false).rows.first
        end

        # A record's UPDATE, or its DELETE without `values`: the changed rows, or
        # nil when Rails' own way has to do it. `constraints` are the attributes
        # that pick the row. Kept as an INSERT's SQL is.
        def __direct_change(table, values, constraints, name)
          return nil if !__direct? || preventing_writes?
          sets = values ? values.values : []
          return nil if sets.size + constraints.size > bind_params_length || !sets.all?(ActiveModel::Attribute)
          # (these are written as IS NULL or 1=0)
          return nil if constraints.any? { |bind| bind.value_before_type_cast.nil? || bind.nil? || bind.unboundable? }

          key = [self.class, table.name, values&.keys, constraints.map(&:name)]
          binds = sets + constraints
          sql = __native__(:Memo, :get, :change, key)
          if :__missing__ == sql
            manager = values ? Arel::UpdateManager.new(table) : Arel::DeleteManager.new(table)
            manager.set(values.transform_keys { |column| table[column] }) if values
            manager.wheres = constraints.map { |bind| table[bind.name].eq(bind) }
            sql, bound = to_sql_and_binds(manager)
            return nil unless bound == binds
            __native__(:Memo, :put, :change, key, sql)
          end

          __direct_write(sql, name, binds, true, false).affected_rows
        end

        # Other statements that answer with the rows they changed: update_all,
        # delete_all, SQL as text
        def update(arel_or_sql, name = nil, binds = []) = __direct_statement(arel_or_sql, name, binds) || super
        def delete(arel_or_sql, name = nil, binds = []) = __direct_statement(arel_or_sql, name, binds) || super

        def __direct_statement(arel_or_sql, name, binds)
          return nil if !binds.empty? || !__direct? || preventing_writes?
          return nil unless arel_or_sql.instance_of?(String) || arel_or_sql.is_a?(Arel::TreeManager)

          sql, binds, preparable, allow_retry = to_sql_and_binds(arel_or_sql)
          __direct_write(sql, name, binds, preparable, allow_retry).affected_rows
        end

        # Runs a write. What was read may have changed: the query cache is cleared.
        def __direct_write(sql, name, binds, keep, allow_retry)
          __dirty_query_cache
          # (a value that can't be cast raises before the transaction begins)
          casted = type_casted_binds(binds)
          materialize_transactions
          payload = {
            sql: sql, name: name, binds: binds, type_casted_binds: casted, async: false, allow_retry: allow_retry,
            connection: self, transaction: current_transaction.user_transaction.presence, affected_rows: 0, row_count: 0
          }
          result = nil
          begin
            instrumenter.instrument("sql.active_record", payload) do |pl|
              result = __run_select(sql, binds, casted, keep)
              pl[:affected_rows] = result.affected_rows
              pl[:row_count] = result.length
            end
          ensure
            dirty_current_transaction
          end
          result
        end

        # BEGIN, COMMIT and the like
        def query_command(sql, name = nil, allow_retry: false, materialize_transactions: true)
          return super if materialize_transactions || name != "TRANSACTION" || !__direct?

          payload = {
            sql: sql, name: name, binds: [], type_casted_binds: [], async: false, allow_retry: allow_retry,
            connection: self, transaction: current_transaction.user_transaction.presence, affected_rows: 0, row_count: 0
          }
          instrumenter.instrument("sql.active_record", payload) do
            begin
              __native__(:SQLite, :command, @raw_connection.__handle, sql) || @raw_connection.execute(sql)
              verified!
            rescue => error
              raise __failed(error, sql, [])
            end
          end
          nil
        end

        private
          # SQL without bound values is kept by its tree, as QueryIntent keeps it
          def __select_sql(arel, binds, preparable, allow_retry)
            key = [self.class, true, preparable, allow_retry, arel] if binds.empty?
            found = key ? __native__(:Memo, :get, :sql, key) : :__missing__
            if :__missing__ != found
              sql, preparable, allow_retry = found
              return [sql, binds, preparable, allow_retry]
            end

            sql, binds, preparable, allow_retry = to_sql_and_binds(arel, binds, preparable, allow_retry)
            __native__(:Memo, :put, :sql, key, [sql, preparable, allow_retry]) if key && binds.empty?
            [sql, binds, preparable, allow_retry]
          end

          def __run_select(sql, binds, casted, keep)
            # SQL as text, run before or not
            if !keep && (ran = __native__(:SQLite, :query, @raw_connection.__handle, sql, casted))
              result = __untyped_result(ran[0], ran[1], 0)
              verified!
              return result
            end

            if keep
              stmt = @statements[sql] || (@statements[sql] = @raw_connection.prepare(sql))
              if (ran = __native__(:SQLite, :run, @raw_connection.__handle, stmt.__stmt, casted, sql))
                result = __untyped_result(ran[0], ran[1], ran[2])
                verified!
                return result
              end
            else
              stmt = @raw_connection.prepare(sql)
            end
            begin
              ran = __native__(:SQLite, :run, @raw_connection.__handle, stmt.__stmt, casted, sql)
              if ran
                cols, rows, affected = ran
              else
                # (a bind the native doesn't take, such as a Blob)
                stmt.reset!
                stmt.bind_params(casted)
                cols, rows = stmt.columns, stmt.to_a
                affected = sql.start_with?("SELECT") ? 0 : @raw_connection.changes
              end
              result = __untyped_result(cols, rows, affected)
            ensure
              stmt.close unless keep
            end
            verified!
            result
          rescue ::RangeError
            raise
          rescue => error
            raise __failed(error, sql, binds)
          end

          # (the driver doesn't know the columns' declared types: Statement#types
          # is all nil)
          def __untyped_result(cols, rows, affected)
            # (a query's results differ in their rows: the rest is kept by the columns' names)
            kept = __native__(:Memo, :get, :result, cols)
            if :__missing__ == kept
              kept = ActiveRecord::Result.new(cols, [], Array.new(cols.size, UNKNOWN_TYPE), affected_rows: 0)
              __native__(:Memo, :put, :result, cols, kept)
            end
            __native__(:Record, :result, kept, rows, affected)
          end
          # (what a type map answers for a type it doesn't have)
          UNKNOWN_TYPE = ActiveModel::Type.default_value

          def __failed(error, sql, binds)
            translated = translate_exception_class(error, sql, binds)
            invalidate_transaction(translated)
            downgrade_connection_after_error(translated)
            translated
          end
      end
    end
  end
end
