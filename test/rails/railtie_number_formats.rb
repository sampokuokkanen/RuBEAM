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

# config.i18n.fallbacks = true
I18n::Railtie.include_fallbacks_module
I18n.fallbacks = I18n::Locale::Fallbacks.new([:en])
puts I18n.t("number.currency.format.unit", locale: :sv)
2.times { puts number_to_currency(1234.5, locale: :sv), number_to_currency(1234.5, locale: :fi), number_to_currency(-1234.5) }
I18n.backend.store_translations(:en, number: { currency: { format: { unit: "$" } } })
2.times { puts number_to_currency(1234.5, locale: :sv) }
