# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToPercentageConverter
      private
        def __written
          return unless kept = __format
          return unless kept[0].instance_of?(String) && text = __native__(:Number, :rounded, number, kept[3], kept[4], kept[5])
          __native__(:Number, :fill, kept[0], text[1] ? "-#{text[0]}" : text[0], "%u")
        end
    end
  end
end
