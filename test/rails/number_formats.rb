# Numbers as the helpers write them, for plain ones and the others; and formats that change
require "action_view"
require "bigdecimal"
require "bigdecimal/util"
require "active_support/core_ext/numeric/conversions"

class Page
  include ActionView::Helpers::NumberHelper
end
PAGE = Page.new
I18n.enforce_available_locales = false

NUMBERS = [0, 1, -1, 5, 101, 999, 1000, -1000, 123456, 1234567, 10**20, 0.0, -0.0, 0.005, 0.015, 1.005, 2.675, 0.125, -0.004, -0.005, -0.5, 0.5, 1.5, 2.5,
           99.995, 999.999, -1234.567, 1e-7, 1.0e10, 1.0e16, 1.5e22, 1.0e-10, Float::MAX, 1234567.1234567891, 0.30000000000000004, Float::INFINITY, -Float::INFINITY, Float::NAN,
           BigDecimal("1.005"), BigDecimal("-0.004"), BigDecimal("1234567.891"), BigDecimal("1e30"), BigDecimal("NaN"), BigDecimal("0"),
           "12", "12.345", "abc", "1,2", "", nil, Rational(1, 3), true].freeze
OPTIONS = [{}, { precision: 0 }, { precision: 1 }, { precision: 5 }, { precision: nil }, { delimiter: "." , separator: "," }, { delimiter: "" }, { delimiter: nil }, { unit: "¥", precision: 0 },
           { unit: "&", format: "%n %u" }, { format: "%n<%u>" }, { negative_format: "(%u%n)" }, { unit: '\1' }, { strip_insignificant_zeros: true },
           { significant: true, precision: 3 }, { round_mode: :up }, { round_mode: :half_even }, { round_mode: :default }, { round_mode: "default" }, { round_mode: "up" }, { locale: :fr }, { locale: "fr" },
           { delimiter_pattern: /(\d+?)(?=(\d\d)+(\d)(?!\d))/ }, { separator: " <b> " }, { raise: false }].freeze

def shown
  value = yield
  "#{value.inspect}#{"!" if value.respond_to?(:html_safe?) && value.html_safe?}"
rescue
  # (which one differs for an infinite number with significant digits)
  "raises"
end

def all(title)
  puts "== #{title}"
  OPTIONS.each do |options|
    # (a negative zero is lost in RuBEAM's BigDecimal, and shows without a precision)
    numbers = options.key?(:precision) && options[:precision].nil? ? NUMBERS.reject { |n| n == 0 } : NUMBERS
    %i[number_to_currency number_with_precision number_to_percentage number_with_delimiter].each do |helper|
      puts "#{helper} #{options}: #{numbers.map { |n| shown { PAGE.public_send(helper, n, options) } }.join(" ")}"
    end
  end
end

all("defaults")
# (as every Rails application has them)
I18n.load_path << File.join($LOAD_PATH.find { |dir| File.exist?(File.join(dir, "active_support/locale/en.yml")) }, "active_support/locale/en.yml")
I18n.backend.reload!
all("Rails' locale file")
I18n.backend.store_translations(:fr, number: { format: { separator: ",", delimiter: " " }, currency: { format: { unit: "€", format: "%n %u" } }, percentage: { format: { delimiter: "" } } })
puts shown { PAGE.number_to_currency(1234.5, locale: :fr) }, shown { PAGE.number_to_percentage(1234.5, locale: :fr) }
I18n.backend.store_translations(:fr, number: { currency: { format: { unit: "F", precision: 3 } } })
puts shown { PAGE.number_to_currency(1234.5, locale: :fr) }
I18n.with_locale(:fr) { puts shown { PAGE.number_to_currency(-1234.5) }, shown { PAGE.number_with_delimiter(1234567) }, shown { PAGE.number_with_precision(1234.5678) } }
puts shown { PAGE.number_to_currency(1234.5) }
I18n.backend.store_translations(:en, number: { format: { round_mode: :up }, currency: { format: { negative_format: "[%n]" } } })
puts shown { PAGE.number_to_currency(-1.001) }, shown { PAGE.number_with_precision(1.0001) }
I18n.backend.reload!
puts shown { PAGE.number_to_currency(-1.001) }, shown { PAGE.number_to_currency(1234.5, locale: :fr) }
puts 1234567.to_fs(:delimited), 1234.5.to_fs(:currency), 12.to_fs(:percentage), 0.5.to_fs(:rounded)
puts Thread.new { PAGE.number_to_currency(9) }.value
600.times { |i| PAGE.number_to_currency(1, unit: "u#{i}") }
puts PAGE.number_to_currency(7, unit: "u5")

# what only says it's an Integer, and texts that gsub reads as more
require "active_support/core_ext/numeric/time"
puts shown { PAGE.number_with_delimiter(1500.seconds) }, shown { ActiveSupport::NumberHelper.number_to_delimited(2.hours) }, shown { PAGE.number_to_currency(1500.seconds) }
N = ActiveSupport::NumberHelper
puts N.number_to_currency(1234.5, delimiter: "\\0"), N.number_to_currency(1234.5, separator: "\\\\"), N.number_to_percentage(1234.5, separator: "\\0")
puts N.number_to_currency(1234.5, unit: "%n", format: "%u%n"), N.number_to_currency(1234.5, separator: "%u")
puts PAGE.number_to_currency(1234.5, unit: "<b>", separator: "&", delimiter: "<", format: "%n %u"), N.number_to_currency(1234.5, unit: "€").class
