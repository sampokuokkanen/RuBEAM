
# RuBEAM: most responses have no Vary yet: the request's headers are the whole of
# it, with nothing to split, strip and compare them with.
module ActionController
  module Rendering
    private
      alias_method :__rails_set_vary_header, :_set_vary_header

      def _set_vary_header
        vary = request.__vary
        __rails_set_vary_header unless vary.nil? || response.__add_header("vary", vary)
      end
  end
end

# RuBEAM: what a render asks before it has anything to do, each answered at once when
# there's nothing: a variant, options to normalize, a content type set by the action.
module ActionController
  module Rendering
    private
      alias_method :__rails_process_variant, :_process_variant
      alias_method :__rails_set_rendered_content_type, :_set_rendered_content_type

      def _process_variant(options)
        request = self.request
        return if ActionDispatch::Request === request && request.__no_variant?

        __rails_process_variant(options)
      end

      def _normalize_options(options)
        unless __native__(:View, :normalized, options)
          # (as Rails has it: under another name its `super` isn't found)
          _normalize_text(options)
          options[:html] = ERB::Util.html_escape(options[:html]) if options[:html]
          options[:status] = ActionDispatch::Response.rack_status_code(options[:status]) if options[:status]
        end
        super
      end

      def _set_rendered_content_type(format)
        if format && response.get_header("content-type").nil?
          self.content_type = format.to_s
        else
          __rails_set_rendered_content_type(format)
        end
      end
  end
end
