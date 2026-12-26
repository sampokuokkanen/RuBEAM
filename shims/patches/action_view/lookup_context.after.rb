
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
        found = __native__(:Memo, :get, :lookup_details, key)
        return found unless found == :__missing__

        found = {}
        RUBEAM_DETAILS.each { |k| found[k] = LookupContext.default_procs[k].call }
        return __native__(:Memo, :put, :lookup_details, key, found)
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
