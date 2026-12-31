# rubeam: a plain number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToRoundedConverter
      private
        def __written
          return unless kept = __format
          return unless text = __native__(:Number, :rounded, number, kept[3], kept[4], kept[5])
          text[1] ? "-#{text[0]}" : text[0]
        end
    end
  end
end
