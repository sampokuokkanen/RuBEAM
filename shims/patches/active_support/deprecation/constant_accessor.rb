# frozen_string_literal: true

# corundum: deprecated constants are served by const_missing on a module built
# at run time in CRuby; constants are resolved at compile time here, so the
# accessor is empty (a deprecated constant must be defined to be used)
module ActiveSupport
  class Deprecation
    module DeprecatedConstantAccessor
    end
  end
end
