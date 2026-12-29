
# RuBEAM: the record is a value, written back where it's kept (the process's
# own state) after each change.
module ActiveSupport
  module ExecutionContext # :nodoc:
    class Record # :nodoc:
      attr_accessor :store, :current_attributes_instances
    end

    class << self
      def set(**options)
        rec = record
        previous_context = options.to_h { |key, _| [key, rec.store[key]] } if block_given?
        merge_store(options)

        if block_given?
          begin
            yield
          ensure
            merge_store(previous_context)
          end
        end
      end

      def []=(key, value)
        rec = record
        store = rec.store
        store[key.to_sym] = value
        rec.store = store
        save(rec)
        @after_change_callbacks.each(&:call) unless @after_change_callbacks.empty?
      end

      def to_h = record.store

      def push
        if @nestable
          rec = record
          rec.push
          save(rec)
        else
          clear
        end
        self
      end

      def pop
        if @nestable
          rec = record
          rec.pop
          save(rec)
        else
          clear
        end
        self
      end

      def flush
        rec = record
        rec.flush
        save(rec)
      end

      private
        def record
          IsolatedExecutionState[:active_support_execution_context] || Record.new
        end

        def save(rec)
          IsolatedExecutionState[:active_support_execution_context] = rec
        end

        def merge_store(options)
          rec = record
          rec.store = rec.store.merge(options)
          save(rec)
          @after_change_callbacks.each(&:call)
        end
    end
  end
end
