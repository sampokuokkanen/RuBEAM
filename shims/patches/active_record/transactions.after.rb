
# Corundum: a transaction has copies of the records saved in it, so it can't
# change the callers' ones when it ends (see ConnectionAdapters::Transaction).
# A record that began the transaction it's saved in is brought up to date right
# after; one saved in a `transaction do … end` around it remembers which, and
# reads the outcome there.
module ActiveRecord
  module Transactions
    def with_transaction_returning_status
      self.class.with_connection do |connection|
        connection.pool.with_pool_transaction_isolation_level(ActiveRecord.default_transaction_isolation_level, connection.transaction_open?) do
          status = nil
          transaction = nil
          began = !connection.current_transaction.joinable?
          callbacks = has_transactional_callbacks?

          implicit_persistence_transaction(connection) do
            transaction = connection.current_transaction
            settle_transaction_record_state
            remember_transaction_record_state
            @_start_transaction_state = @_start_transaction_state.merge(transaction: transaction)

            status = yield
            connection.add_transaction_record(self) if callbacks
            # (not `raise Rollback`: what the failed save left here, as its
            # errors, would be lost)
            transaction.rollback_only! if began && !status
          end

          rolled_back = transaction.state&.rolledback?
          if began
            if callbacks && (done = transaction.finished_record) && done.class == self.class
              done.instance_variables.each { |n| instance_variable_set(n, done.instance_variable_get(n)) }
            elsif rolled_back
              rolledback!(force_restore_state: true, should_run_callbacks: false)
            else
              committed!(should_run_callbacks: false)
            end
            @_start_transaction_state = nil
          end

          status = nil if status && rolled_back
          @_last_transaction_return_status = status
          status
        end
      end
    end

    def new_record? = (state = rolled_back_record_state) ? state[:new_record] : @new_record
    def destroyed? = (state = rolled_back_record_state) ? state[:destroyed] : @destroyed
    def persisted? = !(new_record? || destroyed?)

    private
      def rolled_back_record_state
        state = @_start_transaction_state
        state if state && state[:transaction]&.state&.rolledback?
      end

      # a transaction around an earlier save has ended since
      def settle_transaction_record_state
        return unless (state = @_start_transaction_state) && state[:transaction]&.state&.settled?

        if state[:transaction].state.rolledback?
          rolledback!(force_restore_state: true, should_run_callbacks: false)
        else
          committed!(should_run_callbacks: false)
        end
        @_start_transaction_state = nil
      end
  end
end
