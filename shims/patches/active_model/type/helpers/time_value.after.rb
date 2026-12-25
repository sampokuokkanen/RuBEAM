# Corundum: asked about ten times as a record is saved, for each time in it,
# and nearly always there's nothing to cut off
module ActiveModel
  module Type
    module Helpers
      module TimeValue
        alias_method :__rails_apply_seconds_precision, :apply_seconds_precision

        def apply_seconds_precision(value)
          return value if value.instance_of?(::Time) && precision == 6 && value.__ns % 1000 == 0

          __rails_apply_seconds_precision(value)
        end
      end
    end
  end
end
