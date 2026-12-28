
# RuBEAM: Rails writes these methods as each detail is registered
# (`register_detail(:formats) { … }`); here they're spelled out.
module ActionView
  class LookupContext
    def self.register_detail(name, &block)
      @default_procs = @default_procs.merge(name => block).freeze
      @registered_details = @default_procs.keys.freeze
    end

    module Accessors # :nodoc:
      def default_locale = LookupContext.default_procs[:locale].call
      def default_formats = LookupContext.default_procs[:formats].call
      def default_variants = LookupContext.default_procs[:variants].call
      def default_handlers = LookupContext.default_procs[:handlers].call

      def locale = @details[:locale] || []
      def formats = @details[:formats] || []
      def variants = @details[:variants] || []
      def handlers = @details[:handlers] || []

      def locale=(value)
        value = value.present? ? Array(value) : default_locale
        _set_detail(:locale, value) if value != @details[:locale]
      end

      def formats=(value)
        value = value.present? ? Array(value) : default_formats
        _set_detail(:formats, value) if value != @details[:formats]
      end

      def variants=(value)
        value = value.present? ? Array(value) : default_variants
        _set_detail(:variants, value) if value != @details[:variants]
      end

      def handlers=(value)
        value = value.present? ? Array(value) : default_handlers
        _set_detail(:handlers, value) if value != @details[:handlers]
      end
    end
  end
end

# RuBEAM: formats= runs per render (prepend_formats), usually with every
# registered format (35). Rails' version dups the list and appends to it, which
# here turns the list into a persistent vector and back each call, then
# deduplicates and validates it (15 us, CRuby 0.5). Here a list once validated
# is kept natively (View.formats_known, keyed by the list given), and no list
# is appended to. A list with "*/*" (expanded to the default formats, which
# can be configured) isn't kept. (Mime types are registered at boot: a list
# kept valid stays valid.)
module ActionView
  class LookupContext
    JS_ONLY = [:js].freeze # :nodoc:
    JS_HTML = [:js, :html].freeze # :nodoc:
    ANY = ["*/*"].freeze # :nodoc:

    def formats=(values)
      unless values
        @html_fallback_for_js = values
        return super(values)
      end

      found = __native__(:View, :formats_known, values)
      unless found
        values = Array(values)
        defaults = default_formats if values.include?("*/*")
        found = __native__(:View, :uniq, defaults ? values - ANY : values)
        Template.validate_formats(found)
        if defaults
          found = __native__(:View, :uniq, found + defaults)
        else
          __native__(:View, :formats_keep, values, found)
        end
      end

      @html_fallback_for_js = found == JS_ONLY
      super(@html_fallback_for_js ? JS_HTML : found)
    end
  end
end

# RuBEAM: every view and controller makes a LookupContext, and each works out
# the default details again: the locale with its fallbacks, the formats, the
# handlers (about 1,400 runtime calls a /posts request). They follow from the
# thread's locale, default locale and fallbacks table (each can be the
# thread's own), and settings that change only by a write every process sees
# (ActionView::Base.default_formats, a template handler registered: each bumps
# Native.Notify's version), so with no details given they're kept by those. A
# table changed in place needs nothing more: a locale's fallbacks, once looked
# up, stay as they were, in Ruby too. With a detail registered by the app,
# Rails' way.
module ActionView
  class LookupContext
    RUBEAM_DETAILS = [:locale, :formats, :variants, :handlers].freeze # :nodoc:

    def initialize_details(target, details)
      if details.empty? && target.empty? && LookupContext.registered_details == RUBEAM_DETAILS
        key = [__native__(:Notify, :version), I18n.locale, I18n.default_locale,
               (I18n.fallbacks if I18n.respond_to?(:fallbacks))]
        found = __native__(:Memo, :get_shared, :lookup_details, key)
        return found unless found == :__missing__

        found = {}
        RUBEAM_DETAILS.each { |k| found[k] = LookupContext.default_procs[k].call }
        return __native__(:Memo, :put_shared, :lookup_details, key, found)
      end

      LookupContext.registered_details.each do |k|
        target[k] = details[k] || LookupContext.default_procs[k].call
      end
      target
    end
    private :initialize_details
  end
end

# RuBEAM: Rails sets the locale on I18n.config (or the config it wraps), an
# object it holds for a moment. Under value semantics that's a copy and the
# write would be lost; I18n.locale= stores it in the thread's config itself.
module ActionView
  class LookupContext
    def locale=(value)
      I18n.locale = value if value
      super(default_locale)
    end
  end
end

# RuBEAM: a request looks up the same few templates every time (its view, each
# layout its controller may have, its partials), 2.5 us each: the details
# merged and hashed, the prefixes gone through, the details compared. What a
# search finds follows from the resolvers, the details and what's asked for,
# until a resolver's cache is cleared (as when views are reloaded), so it's
# kept by those (RuBEAM::Native::View.template_found), a search that found
# nothing too, as Rails' resolvers keep both. Only for Rails' own resolver
# over files, with the cache on, and no option but `formats`.
module ActionView
  class LookupContext
    module ViewPaths
      alias_method :__rails_find, :find
      alias_method :__rails_find!, :find!

      def find(name, prefixes = [], partial = false, keys = [], options = {})
        paths = @view_paths.__rubeam_key
        at = self.details_key if paths && (options.empty? || (options.size == 1 && options.key?(:formats)))
        return __rails_find(name, prefixes, partial, keys, options) unless at

        id = at.__rubeam_id
        formats = options.empty? ? false : options[:formats]
        found = __native__(:View, :template_found, paths, id, name, prefixes, partial, keys, formats)
        return found unless :__missing__ == found

        # (read before the search: one that a clear overtakes isn't kept)
        version = __native__(:View, :templates_version)
        found = __rails_find(name, prefixes, partial, keys, options)
        __native__(:View, :template_keep, version, paths, id, name, prefixes, partial, keys, formats, found)
      end

      def find!(name, prefixes = [], partial = false, keys = [], options = {})
        find(name, prefixes, partial, keys, options) || __rails_find!(name, prefixes, partial, keys, options)
      end
      alias :find_template :find!
    end
  end
end
