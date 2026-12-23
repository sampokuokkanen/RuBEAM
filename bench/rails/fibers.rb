# Falcon runs each request in a fiber: Rails' state goes by fiber, as Rails' guide
# to its settings says to for such a server
require "active_support"
require "active_support/isolated_execution_state"
ActiveSupport::IsolatedExecutionState.isolation_level = :fiber
