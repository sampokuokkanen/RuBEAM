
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
