# Corundum: a tag's attributes are written natively for the common values
# (Corundum.Native.View.tag_options; it follows tag_options and append_tag_option
# above, and answers :__corundum_fallback__ for anything else). Each attribute
# took a dozen method calls and two escapes: 5 µs of a link_to's 8.
module ActionView
  module Helpers
    module TagHelper
      class TagBuilder
        alias_method :__rails_tag_options, :tag_options

        def tag_options(options, escape = true) # :nodoc:
          found = __native__(:View, :tag_options, options, escape, TAG_TYPES)
          :__corundum_fallback__ == found ? __rails_tag_options(options, escape) : found
        end
      end
    end
  end
end
