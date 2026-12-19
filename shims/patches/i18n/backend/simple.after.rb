
# corundum: hashes are values, so a translation table is read, merged and
# written back (CRuby merges into the shared hash `translations[locale]`)
#
# The backend is one object for everybody (`I18n.backend`, kept in a class
# variable): a holder, published once its translations are loaded, so every
# process (every request) reads them. As a value, what init_translations stored
# went to a copy, and each lookup loaded the YAML files again (6 ms an I18n.t).
require "corundum/holder"

module I18n
  module Backend
    class Simple
      include Corundum::Holder
    end
  end
end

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
          # (translations are global: once published, stored ones are published
          # too. Each publish makes the VM scan every process; apps store theirs
          # at boot)
          __native__(:Holder, :publish, self) if @initialized
          current
        end

        def init_translations
          load_translations
          @initialized = true
          __native__(:Holder, :publish, self)
        end

        def translations(do_init: false)
          init_translations if do_init && !initialized?
          @translations ||= {}
        end
      end
    end
  end
end
