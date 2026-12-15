# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/kernel/reporting.rb (MIT).
# There's no $VERBOSE to toggle (globals don't exist), so the warning helpers
# just run their block.
module Kernel
  def silence_warnings = yield
  def enable_warnings = yield
  def with_warnings(_flag) = yield

  # Blocks and ignores any exception passed as argument if raised within the block.
  def suppress(*exception_classes)
    yield
  rescue *exception_classes
  end
end
