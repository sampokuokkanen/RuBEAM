# Corundum: `I18n.fallbacks[locale]` stores what it computes in the Fallbacks
# hash, but that hash is a value read from a class variable, so the store was
# lost and every lookup context (one per view) computed the fallbacks again:
# a third of a view's 20 µs. The result follows from the mappings, the defaults
# and the locale alone, so it's kept in the shared memo table under those.
module I18n
  module Locale
    class Fallbacks
      def [](locale)
        raise InvalidLocale.new(locale) if locale.nil?
        raise Disabled.new('fallback#[]') if locale == false
        locale = locale.to_sym
        found = super
        return found if found

        key = [@map, @defaults, locale]
        found = __native__(:Memo, :get, :i18n_fallbacks, key)
        return found unless :__missing__ == found

        __native__(:Memo, :put, :i18n_fallbacks, key, compute(locale))
      end
    end
  end
end
