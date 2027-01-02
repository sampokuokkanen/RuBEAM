# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToPercentageConverter
      def self.__written(number, opts)
        return unless equal?(NumberToPercentageConverter) && kept = __format(opts)
        __native__(:Number, :percentage, number, kept)
      end
    end
  end
end
