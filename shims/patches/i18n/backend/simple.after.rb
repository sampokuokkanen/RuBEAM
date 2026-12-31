# gem: i18n

# rubeam: hashes are values, so a translation table is read, merged and
# written back (CRuby merges into the shared hash `translations[locale]`)
#
# The backend is one object for everybody (`I18n.backend`, kept in a class
# variable): a holder, published once its translations are loaded, so every
# process (every request) reads them. As a value, what init_translations stored
# went to a copy, and each lookup loaded the YAML files again (6 ms an I18n.t).
require "rubeam/holder"

module I18n
  module Backend
    class Simple
      include RuBEAM::Holder

      # (published empty as well: a thread that asks before anything is loaded reads that
      # nothing is, and loads it. An object only one process knows raises in the others)
      def self.new(...)
        backend = super
        __native__(:Holder, :publish, backend)
        backend
      end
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
          @__version = Object.new.object_id unless @loading
          # (translations are global, so what's stored is published. Each publish makes
          # the VM scan every process: the files' are published once, when all are read)
          __native__(:Holder, :publish, self) unless @loading
          current
        end

        def init_translations
          @loading = true
          begin
            load_translations
          ensure
            @loading = false
          end
          @initialized = true
          @__version = Object.new.object_id
          __native__(:Holder, :publish, self)
        end

        # A number that's another once the translations change, or the backend, for what's worked
        # out from them (ActiveSupport::NumberHelper). nil: not all are there.
        def translations_version = initialized? ? @__version : nil

        # For a copy that finds its texts in another way: every process sees it from here on
        def __new_version
          @__version = Object.new.object_id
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
