# RuBEAM: Mail changes each line in place, inside the list it iterates over
# (`lines.each { |line| line.gsub!(…) }.join`); here the changed lines are collected.
module Mail
  module Encodings
    def Encodings.value_decode(str)
      return str unless ENCODED_VALUE.match?(str)

      collapse_adjacent_encodings(str).map do |line|
        line.gsub(ENCODED_VALUE) do |string|
          case $2
          when *B_VALUES then b_value_decode(string)
          when *Q_VALUES then q_value_decode(string)
          end
        end
      end.join("")
    end
  end
end
