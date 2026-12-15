
# corundum: hashes are values, so a translation table is read, merged and
# written back (CRuby merges into the shared hash `translations[locale]`)
module I18n
  module Backend
    class Simple
      module Implementation
        def store_translations(locale, data, options = EMPTY_HASH)
          if I18n.enforce_available_locales &&
            I18n.available_locales_initialized? &&
            !I18n.locale_available?(locale)
            return data
          end
          locale = locale.to_sym
          data = Utils.deep_symbolize_keys(data) unless options.fetch(:skip_symbolize_keys, false)
          table = translations
          current = table[locale] || {}
          current = Utils.deep_merge!(current, data)
          table[locale] = current
          @translations = table
          current
        end

        def translations(do_init: false)
          init_translations if do_init && !initialized?
          @translations ||= {}
        end
      end
    end
  end
end
