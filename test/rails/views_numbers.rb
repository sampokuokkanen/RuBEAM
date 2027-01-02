# The views' number helpers without options: each kind of number, a changed format, and a program's own converter
require "active_support/all"
require "action_view"
require "bigdecimal"
I18n.available_locales = %i[en de]
class ThousandsConverter < ActiveSupport::NumberHelper::NumberToRoundedConverter
  self.namespace = :thousands
  def convert = "#{number / 1000}k"
end
view = ActionView::Base.with_empty_template_cache.with_view_paths([])
numbers = [0, 5, -1234567, 1234.5, -0.004, 1e20, BigDecimal("12345.675"), BigDecimal("-0.1"), "1234.5", "x<y", "", nil, 3r, 1234567890123]
helpers = %i[number_to_currency number_to_percentage number_with_delimiter number_with_precision number_to_human number_to_human_size number_to_phone]
2.times do
  helpers.each do |h|
    puts "#{h}: " + numbers.map { |n| t = view.public_send(h, n); [t, t.html_safe?].inspect }.join(" ")
    puts "  " + [5, -1234.5, "<"].map { |n| view.public_send(h, n, {}).inspect + view.public_send(h, n, raise: false).inspect }.join(" ")
  end
  p view.number_to_currency(BigDecimal("NaN")), view.number_with_precision(Float::NAN), view.number_to_percentage(Float::INFINITY)
  I18n.with_locale(:de) { puts view.number_to_currency(1234.5), view.number_with_delimiter(1234) }
  I18n.backend.store_translations(:en, number: { currency: { format: { unit: "<£>", format: "%n %u" } } })
end
begin
  I18n.with_locale(:xx) { view.number_to_currency(1) }
rescue => e
  puts e.class
end
p ThousandsConverter.convert("5000".to_i, { precision: 1 }), ThousandsConverter.convert(7000, {})

# a view with its own of what Rails does before
class NumberView < ActionView::Base
  def compiled_method_container = self.class
  private def escape_unsafe_options(options) = super(options).reverse_merge(precision: 1)
end
2.times { p NumberView.with_view_paths([]).number_to_currency(5), view.number_to_currency(5) }

# an object that was extended with one
module Short
  private def escape_unsafe_options(options) = super(options).merge(precision: 1)
end
class Prices
  include ActionView::Helpers::NumberHelper
end
long = Prices.new
short = Prices.new
short.extend(Short)
2.times { p long.number_to_currency(5), short.number_to_currency(5) }

# and a converter whose settings change, in a locale that has no formats
I18n.enforce_available_locales = false
rounded = ActiveSupport::NumberHelper::NumberToRoundedConverter
before = rounded.namespace
p rounded.convert(1.23456, { locale: :yy })
rounded.namespace = :currency
p rounded.convert(1.23456, { locale: :yy })
rounded.namespace = before
p rounded.convert(1.23456, { locale: :yy })
