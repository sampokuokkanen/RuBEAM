# Corundum: shared, changing state behind a handle (see Corundum::Holder).
#
# The records in a transaction are copies of the callers' ones, added after
# each save. The latest version of each runs the callbacks; the record being
# saved takes its state from there (see Transactions#with_transaction_returning_status).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class TransactionState
      include Corundum::Holder

      # (a savepoint's records are settled with the transaction around it)
      def full_commit!
        @children&.each { |c| c.full_commit! unless c.rolledback? }
        @state = :fully_committed
      end

      def settled? = @state == :fully_committed || rolledback?
    end

    class Transaction
      include Corundum::Holder

      def add_record(record, ensure_finalize = true)
        @records = (@records || []) + [record] if ensure_finalize
      end

      def records = @records

      # roll back when the block ends, without an exception
      def rollback_only! = @rollback_only = true
      def rollback_only? = @rollback_only

      # the last record added, as its callbacks left it
      def finished_record = @records&.last

      def before_commit_records
        if @run_commit_callbacks
          @records = latest_records.each(&:before_committed!)
          @callbacks&.each(&:before_commit)
        end
      end

      def commit_records
        if @run_commit_callbacks
          @records = latest_records.map do |record|
            record.committed!(should_run_callbacks: record.trigger_transactional_callbacks?)
            record
          end
          @callbacks&.each(&:after_commit)
        else
          @records&.each { |record| connection.add_transaction_record(record) }
          connection.current_transaction.append_callbacks(@callbacks) if @callbacks
        end
      end

      def rollback_records
        @records = latest_records.map do |record|
          record.rolledback!(force_restore_state: full_rollback?, should_run_callbacks: record.trigger_transactional_callbacks?)
          record
        end
        @callbacks&.each(&:after_rollback)
      end

      private
        # each record once, where its last version was added (the rules are
        # prepare_instances_to_run_callbacks_on's)
        def latest_records
          latest = []
          (@records || []).each do |record|
            if i = latest.index { |r| r == record }
              earlier = latest[i]
              next if record.class.run_commit_callbacks_on_first_saved_instances_in_transaction
              next if earlier.destroyed? && !record.destroyed?

              record._new_record_before_last_commit = true if earlier._new_record_before_last_commit
              latest.delete_at(i)
            end
            latest << record
          end
          latest
        end
    end

    class TransactionManager
      include Corundum::Holder

      # (no Thread#raise or Thread#kill here, so no interrupts to guard against)
      def within_new_transaction(isolation: nil, joinable: true)
        isolation ||= @connection.pool.pool_transaction_isolation_level
        transaction = begin_transaction(isolation: isolation, joinable: joinable)
        begin
          yield transaction.user_transaction
        rescue Exception => error
          rollback_transaction
          after_failure_actions(transaction, error)
          raise
        ensure
          unless error
            if transaction.rollback_only?
              rollback_transaction
            else
              begin
                commit_transaction
              rescue ActiveRecord::ConnectionFailed
                transaction.invalidate! unless transaction.state.completed?
                raise
              rescue Exception
                rollback_transaction(transaction) unless transaction.state.completed?
                raise
              end
            end
          end
        end
      ensure
        unless transaction&.state&.completed?
          @connection.throw_away!
          transaction&.incomplete!
          if transaction && (index = @stack.index(transaction))
            @stack.slice!(index..)
          end
        end
      end
    end
  end
end
