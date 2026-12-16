
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
# The visitors append to one collector, whether or not they use what `<<` returns.
require "corundum/holder"

module Arel
  module Collectors
    class SubstituteBinds
      include Corundum::Holder

      # (the buffer and @sql are one String in Ruby)
      def value = @delegate.is_a?(String) ? @delegate : @delegate.value

      def <<(str)
        @delegate << str
        self
      end
    end
  end
end
