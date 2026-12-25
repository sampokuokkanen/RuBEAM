
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
# The visitors append to one collector, whether or not they use what `<<` returns.
require "rubeam/holder"

module Arel
  module Collectors
    class SubstituteBinds
      include RuBEAM::Holder

      # (the buffer and @sql are one String in Ruby)
      def value = @delegate.is_a?(String) ? @delegate : @delegate.value

      def <<(str)
        @delegate << str
        self
      end
    end
  end
end
