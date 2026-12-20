
# Corundum: Rails writes these methods as each detail is registered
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

# Corundum: formats= runs per render (prepend_formats), usually with every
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
