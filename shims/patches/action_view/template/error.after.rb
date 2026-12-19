# Corundum: the wrapped error is an argument, not `$!` (there are no global
# variables). Template#handle_render_error passes it (template.after.rb).
module ActionView
  class Template
    class Error
      def initialize(template, cause)
        super(cause.message)
        @cause = cause
        if @cause.is_a?(SyntaxError)
          @cause = ActiveSupport::SyntaxErrorProxy.new(@cause)
        end
        @template, @sub_templates = template, nil
      end
    end
  end
end
