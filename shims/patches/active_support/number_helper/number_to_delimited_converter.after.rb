# rubeam: a whole number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToDelimitedConverter
      def self.__written(number, opts)
        return unless equal?(NumberToDelimitedConverter)
        return unless number.is_a?(Integer) && kept = __format(opts)
        __native__(:Number, :delimit, number, kept[5])
      end
    end
  end
end
