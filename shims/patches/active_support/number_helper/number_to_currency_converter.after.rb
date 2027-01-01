# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToCurrencyConverter
      def self.__written(number, opts)
        return unless equal?(NumberToCurrencyConverter) && kept = __format(opts)
        __native__(:Number, :currency, number, kept)
      end
    end
  end
end
