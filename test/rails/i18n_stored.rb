# Translations stored before anything is looked up are every thread's
require "active_model"
I18n.backend.store_translations(:en, greeting: "Hello")
p Thread.new { I18n.t(:greeting) }.value, I18n.t(:greeting)
Thread.new { I18n.backend.store_translations(:en, later: "Later") }.join
p I18n.t(:later), Thread.new { I18n.t(:greeting) }.value, I18n.t("errors.messages.blank")
other = I18n::Backend::Simple.new
other.store_translations(:en, x: "ex")
p Thread.new { other.translate(:en, :x) }.value, other.translate(:en, :x)
