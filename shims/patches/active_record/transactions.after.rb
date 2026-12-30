
# RuBEAM: a transaction keeps only the records with transactional callbacks
# (see ConnectionAdapters::Transaction). Another that began the transaction it's
# saved in is brought up to date right after; one saved in a
# `transaction do … end` around it remembers its state, and reads the outcome there.
module ActiveRecord
  module Transactions
    def with_transaction_returning_status
      # (one that a class keeps is changed for every thread, at the end, or not at all: RuBEAM.Kept)
      kept = __native__(:Kept, :hold, self)
      self.class.with_connection do |connection|
        connection.pool.with_pool_transaction_isolation_level(ActiveRecord.default_transaction_isolation_level, connection.transaction_open?) do
          status = nil
          transaction = nil
          began = !connection.current_transaction.joinable?
          callbacks = has_transactional_callbacks?

          implicit_persistence_transaction(connection) do
            transaction = connection.current_transaction
            settle_transaction_record_state
            # (before the save, as in Rails: before the records it saves with it)
            connection.add_transaction_record(self) if callbacks
            remember_transaction_record_state
            @_start_transaction_state = @_start_transaction_state.merge(outcome: transaction.state)

            status = yield
            # (not `raise Rollback`: what the failed save left here, as its
            # errors, would be lost)
            transaction.rollback_only! if began && !status
          end

          rolled_back = transaction.state&.rolledback?
          if began
            if callbacks && transaction.records
              # the transaction did, with the callbacks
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
    ensure
      __native__(:Kept, :settle, self) if kept
    end

    def new_record? = (state = rolled_back_record_state) ? state[:new_record] : @new_record
    def destroyed? = (state = rolled_back_record_state) ? state[:destroyed] : @destroyed
    def persisted? = !(new_record? || destroyed?)

    private
      def rolled_back_record_state
        state = @_start_transaction_state
        state if state && state[:outcome]&.rolledback?
      end

      # a transaction around an earlier save has ended since
      def settle_transaction_record_state
        return unless (state = @_start_transaction_state) && state[:outcome]&.settled?

        if state[:outcome].rolledback?
          rolledback!(force_restore_state: true, should_run_callbacks: false)
        else
          committed!(should_run_callbacks: false)
        end
        @_start_transaction_state = nil
      end
  end
end

# RuBEAM: a record that the transaction stored in a class is everyone's by now
# (RuBEAM.Kept). How the transaction ended is still written in it, for all, by the
# thread that ran it.
module ActiveRecord
  class Base
    def before_committed!
      kept = __native__(:Kept, :hold, self, true)
      super
    ensure
      __native__(:Kept, :settle, self) if kept
    end

    def committed!(should_run_callbacks: true)
      kept = __native__(:Kept, :hold, self, true)
      super
    ensure
      __native__(:Kept, :settle, self) if kept
    end

    def rolledback!(force_restore_state: false, should_run_callbacks: true)
      kept = __native__(:Kept, :hold, self, true)
      super
    ensure
      __native__(:Kept, :settle, self) if kept
    end
  end
end

# `after_create_commit` and the others put the options in the arguments first
# and add the condition for `on: :create` to them after: the arguments had a
# copy, without it, and the callback ran for every action. Here it's added
# first. (`set_callback(:commit, :after, on: …)`, called directly, does the same
# and still loses it: use after_commit.)
module ActiveRecord
  module Transactions
    module ClassMethods
      def set_options_for_callbacks!(position, args, enforced_options = {})
        options = args.extract_options!
        options = options.merge(enforced_options, enforced_prepend_option(position, options))

        if options[:on]
          fire_on = Array(options[:on]).freeze
          assert_valid_transaction_action(fire_on)
          options[:if] = [-> { transaction_include_any_action?(fire_on) }, *options[:if]]
        end

        args << options
      end
    end
  end
end
