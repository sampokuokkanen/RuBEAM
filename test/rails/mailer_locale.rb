# A mail's templates are looked up in the locale its action sets
require "action_mailer"

I18n.available_locales = [:en, :fi]
ActionMailer::Base.delivery_method = :test

class LettersMailer < ActionMailer::Base
  self.view_paths = [File.expand_path("locale_views", __dir__)]
  default from: "app@example.com", to: "you@example.com"

  def welcome(locale) = I18n.with_locale(locale) { mail(subject: "Hi") }
end

%i[en fi en].each { |l| puts "#{l}: #{LettersMailer.welcome(l).body.to_s.strip} #{I18n.locale}" }
I18n.with_locale(:fi) { puts LettersMailer.welcome(:en).body.to_s.strip, I18n.locale }
puts I18n.locale
