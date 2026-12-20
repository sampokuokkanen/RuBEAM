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

# Corundum: and the whole tag, for a name and content of the common kinds
# (Corundum.Native.View.content_tag): 2.5 µs of a link_to's 4 were this method.
module ActionView
  module Helpers
    module TagHelper
      class TagBuilder
        alias_method :__rails_content_tag_string, :content_tag_string

        def content_tag_string(name, content, options, escape = true) # :nodoc:
          found = __native__(:View, :content_tag, name, content, options, escape, TAG_TYPES)
          :__corundum_fallback__ == found ? __rails_content_tag_string(name, content, options, escape) : found.html_safe
        end
      end
    end
  end
end

# (TAG_TYPES as a map for the natives above, once)
__native__(:View, :load_tag_types, ActionView::Helpers::TagHelper::TAG_TYPES)
