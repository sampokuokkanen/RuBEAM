# Corundum: prepend_formats runs per render, and `formats | current`
# deduplicates every registered format (35 symbols, 3 us); the same lists come
# back each render, so the union is kept natively (View.formats_union).
module ActionView
  class AbstractRenderer
    private
      def prepend_formats(formats) # :doc:
        formats = Array(formats)
        return if formats.empty? || @lookup_context.html_fallback_for_js

        current = @lookup_context.formats
        if formats.size == 1 && !current.empty? && formats.first.equal?(current.first)
          @lookup_context.formats = current
        else
          @lookup_context.formats = __native__(:View, :formats_union, formats, current)
        end
      end
  end
end
