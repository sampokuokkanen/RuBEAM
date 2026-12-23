# Corundum: collecting queries for EXPLAIN is this process's own: while it
# lasts, which subscribers hear an event is worked out each time, not read
# from or kept for every process (Corundum::Native::Notify,
# active_support/notifications/fanout.after.rb).
module ActiveRecord
  class ExplainRegistry
    alias_method :__rails_start, :start
    alias_method :__rails_reset, :reset

    def start
      __rails_start
      __native__(:Notify, :local_set, :explain, true)
    end

    def reset
      __rails_reset
      __native__(:Notify, :local_set, :explain, false)
    end

    def collect=(value)
      @collect = value
      __native__(:Notify, :local_set, :explain, !!value)
    end
  end
end

# Corundum: `ExplainRegistry.queries << query` appended to a copy of the
# registry's list, and `ExplainRegistry.start` started a copy: the registry,
# this process's (IsolatedExecutionState), is stored back after each change.
module ActiveRecord
  class ExplainRegistry
    # (the class-level calls changed a copy of the registry too: each is
    # stored back)
    class << self
      def __corundum_add_query(query) # :nodoc:
        registry = instance
        registry.__corundum_add_query(query)
        ActiveSupport::IsolatedExecutionState[:active_record_explain_registry] = registry
      end

      def start
        registry = instance
        registry.start
        ActiveSupport::IsolatedExecutionState[:active_record_explain_registry] = registry
        nil
      end

      def reset
        registry = instance
        registry.reset
        ActiveSupport::IsolatedExecutionState[:active_record_explain_registry] = registry
        nil
      end

      def collect=(value)
        registry = instance
        registry.collect = value
        ActiveSupport::IsolatedExecutionState[:active_record_explain_registry] = registry
      end
    end

    def __corundum_add_query(query) # :nodoc:
      @queries << query
    end

    class Subscriber
      def finish(name, id, payload)
        if ExplainRegistry.collect? && !ignore_payload?(payload)
          ExplainRegistry.__corundum_add_query(payload.values_at(:sql, :binds))
        end
      end
    end
  end
end
