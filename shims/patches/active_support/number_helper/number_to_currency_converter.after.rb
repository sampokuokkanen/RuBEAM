# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToCurrencyConverter
      private
        def __written
          return unless kept = __format
          format, negative_format, unit, precision, separator, delimiter = kept
          return unless format.instance_of?(String) && negative_format.instance_of?(String) && unit.instance_of?(String)
          return unless text = __native__(:Number, :rounded, number, precision, separator, delimiter, true)
          __native__(:Number, :fill, text[1] ? negative_format : format, text[0], unit)
        end
    end
  end
end
