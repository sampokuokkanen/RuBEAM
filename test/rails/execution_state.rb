require "active_support"
require "active_support/isolated_execution_state"
require "active_support/notifications"

# ActiveSupport::IsolatedExecutionState: per-thread state (each key its own
# process-dictionary entry in Corundum)
S = ActiveSupport::IsolatedExecutionState
p S[:a], S.key?(:a)
S[:a] = 1
S[:n] = nil
p S[:a], S.key?(:a), S.key?(:n), S[:n]
p S.delete(:a), S.delete(:a), S.key?(:a)
S[:list] = [1]
p S[:list]
p Thread.new { [S[:n], S.key?(:n), (S[:t] = 2)] }.value, S[:t]
p S.clear, S.key?(:n), S[:list]
p S.isolation_level, S.context.nil?

# Instrumenter#start/#finish keep a stack of handles in that state
ActiveSupport::Notifications.subscribe("x.test") { |name, start, finish, id, payload| p [name, payload, finish >= start] }
i = ActiveSupport::Notifications.instrumenter
i.start("x.test", { n: 1 })
i.start("x.test", { n: 2 })
i.finish("x.test", { n: 2 })
i.finish("x.test", { n: 1 })
p S[:_fanout_handle_stack]
