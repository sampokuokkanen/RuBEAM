# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToRoundedConverter
      def self.__written(number, opts)
        return unless equal?(NumberToRoundedConverter) && kept = __format(opts)
        __native__(:Number, :plain, number, kept)
      end
    end
  end
end
