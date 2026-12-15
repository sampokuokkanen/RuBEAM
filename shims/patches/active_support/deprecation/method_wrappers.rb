# frozen_string_literal: true

require "active_support/core_ext/array/extract_options"

# corundum: CRuby rewraps each method at run time to warn before calling it;
# methods are compiled once here, so deprecated methods keep working without
# the warning
module ActiveSupport
  class Deprecation
    module MethodWrapper
      def deprecate_methods(target_module, *method_names)
        nil
      end
    end
  end
end
