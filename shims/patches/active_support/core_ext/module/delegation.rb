# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/module/delegation.rb (MIT).
# `delegate` / `delegate_missing_to` are expanded at compile time (see
# active_support/delegation.rb here).
require "active_support/delegation"

class Module
  DelegationError = ActiveSupport::DelegationError # :nodoc:
end
