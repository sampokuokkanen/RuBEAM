# rubeam: a whole number is written natively (number_converter.after.rb)
module ActiveSupport
  module NumberHelper
    class NumberToDelimitedConverter
      private
        def __written
          return unless number.is_a?(Integer) && kept = __format
          __native__(:Number, :delimit, number, kept[5])
        end
    end
  end
end
