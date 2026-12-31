# The kept formats of the number helpers: translations that are Procs, fallbacks, more formats than are kept
require "active_support"
require "active_support/rails"
require "active_support/number_helper"
require "rails"
require "active_support/i18n_railtie"
def number_to_currency(...) = ActiveSupport::NumberHelper.number_to_currency(...)
def number_to_delimited(...) = ActiveSupport::NumberHelper.number_to_delimited(...)

I18n.available_locales = %i[en fi sv]
puts number_to_currency(1234.5), number_to_delimited(1234567)

I18n.backend.store_translations(:fi, number: { currency: { format: ->(*) { { unit: Thread.current[:money], format: "%n %u" } } } })
%w[A B].each do |unit|
  Thread.current[:money] = unit
  2.times { puts number_to_currency(1234.5, locale: :fi) }
end
I18n.backend.store_translations(:fi, number: { currency: { format: { unit: "e", format: "%n %u" } } })
2.times { puts number_to_currency(1234.5, locale: :fi) }
I18n.backend.store_translations(:sv, number: { format: :"number.other", other: { delimiter: "_" } })
2.times { puts number_to_delimited(1234567, locale: :sv) }

1200.times { |i| s = number_to_currency(i, unit: "u#{i} "); puts s if s != "u#{i} #{number_to_delimited(i)}.00" }
puts number_to_currency(5, unit: "u7 "), number_to_currency(5, unit: "u1199 ")
I18n.backend.store_translations(:en, number: { currency: { format: { unit: "£" } } })
puts number_to_currency(5), number_to_currency(5)

# Symbols that lead to Procs, at any depth
I18n.available_locales = %i[en fi sv da nb]
I18n.backend.store_translations(:da, number: { format: :"number.mine", mine: ->(*) { { delimiter: Thread.current[:money] } } })
I18n.backend.store_translations(:nb, number: :"numbers", numbers: { format: { delimiter: "'" } })
%w[A B].each do |mark|
  Thread.current[:money] = mark
  puts number_to_delimited(1234567, locale: :da), number_to_delimited(1234567, locale: "da"), number_to_delimited(1234567, locale: :nb)
end

# a locale that isn't available any more
puts number_to_currency(5, locale: :fi)
I18n.available_locales = %i[en sv]
begin
  puts number_to_currency(5, locale: :fi)
rescue I18n::InvalidLocale => e
  puts e.class, e.message
end
I18n.available_locales = %i[en fi sv nn]

# config.i18n.fallbacks = true
I18n.fallbacks = I18n::Locale::Fallbacks.new([:en])
puts number_to_currency(5, locale: :nn)
I18n.backend.store_translations(:en, hello: "hello")
I18n::Railtie.include_fallbacks_module
Thread.new { puts number_to_currency(5, locale: :nn), I18n.t("hello", locale: :nn) }.join
puts number_to_currency(5, locale: :nn), I18n.t("hello", locale: :nn)
puts I18n.t("number.currency.format.unit", locale: :sv)
2.times { puts number_to_currency(1234.5, locale: :sv), number_to_currency(1234.5, locale: :fi), number_to_currency(-1234.5) }
I18n.backend.store_translations(:en, number: { currency: { format: { unit: "$" } } })
2.times { puts number_to_currency(1234.5, locale: :sv) }
