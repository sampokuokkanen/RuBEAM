# I18n's translations, loaded once and read from every thread (each a BEAM
# process): lookups, interpolation, pluralization, defaults, translations stored
# at run time, and Active Model's error messages.
require "active_model"

I18n.backend.store_translations(:en, greeting: "Hello, %{name}", apples: { one: "one apple", other: "%{count} apples" })
p I18n.t(:greeting, name: "Ann"), I18n.t(:apples, count: 1), I18n.t(:apples, count: 3)
p I18n.t("errors.messages.blank"), I18n.t(:missing, default: "fallback"), I18n.backend.initialized?

class Person
  include ActiveModel::Model
  attr_accessor :name
  validates :name, presence: true, length: { maximum: 3 }
end

results = 3.times.map do |i|
  Thread.new do
    pr = Person.new(name: i.zero? ? nil : "long name")
    pr.valid?
    [I18n.t(:greeting, name: "T#{i}"), I18n.t(:apples, count: i), pr.errors.full_messages, I18n.backend.initialized?]
  end.value
end
results.each { |r| p r }

I18n.backend.store_translations(:en, greeting: "Hi, %{name}")
p I18n.t(:greeting, name: "Bo"), Thread.new { [I18n.t(:greeting, name: "Cy"), I18n.t("errors.messages.too_long", count: 5)] }.value

# locale fallbacks, computed once and kept for every thread
require "i18n/backend/fallbacks"
I18n.fallbacks = I18n::Locale::Fallbacks.new(:"en-GB", :"de-AT" => :"de-DE", ca: :"es-ES")
p I18n.fallbacks[:"de-AT"], I18n.fallbacks[:ca], I18n.fallbacks["en-US"]
p Thread.new { [I18n.fallbacks[:"de-AT"], I18n.fallbacks[:"fr-CA"]] }.value
# mapped through the object I18n.fallbacks returns, then seen by every thread
I18n.fallbacks.map(:"ar-PS" => :"he-IL", sms: [:"se-FI", :"fi-FI"])
fallbacks = I18n.fallbacks
fallbacks.map(ca: :"fr-FR")
p I18n.fallbacks[:"ar-PS"], I18n.fallbacks[:sms], I18n.fallbacks[:ca], I18n.fallbacks.empty?
p Thread.new { I18n.fallbacks[:"ar-EG"] }.value, I18n::Locale::Fallbacks.new.empty?, I18n.fallbacks.defaults
p I18n::Locale::Fallbacks.new(:"en-GB", ca: :"es-ES").inspect
