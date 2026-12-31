
# Rails makes a subclass per template cache, to have somewhere to define the
# compiled templates and to drop them all on reload. Classes are closed here and
# nothing reloads: the view class is its own container.
module ActionView
  class Base
    def self.with_empty_template_cache = self
    def self.compiled_method_container = self
    def compiled_method_container = self.class
  end
end

# A view is one object for the templates and helpers that render with it (an
# `@title` set in a template is seen by its layout), as in Ruby.
require "rubeam/holder"

module ActionView
  class Base
    include RuBEAM::Holder
  end
end

# Rails tells an ArgumentError of the template's call (a local it doesn't declare, or
# one it needs) from one raised further in by the error's backtrace, which has no
# Ruby frames here: the call failed if the locals don't fit the parameters. (Rails
# also takes one raised by the template's own code for the call's, and adds "for
# <template>" to its message; here it's left as it was raised.)
module ActionView
  class Base
    def _run(method, template, locals, buffer, add_to_stack: true, has_strict_locals: false, &block)
      _old_output_buffer, _old_virtual_path, _old_template = @output_buffer, @virtual_path, @current_template
      @current_template = template if add_to_stack
      @output_buffer = buffer

      if has_strict_locals
        begin
          public_send(method, locals, buffer, **locals, &block)
        rescue ArgumentError => argument_error
          parameters = self.class.instance_method(method).parameters
          needed = parameters.filter_map { |kind, name| name if kind == :keyreq }
          declared = needed + parameters.filter_map { |kind, name| name if kind == :key }
          any = parameters.any? { |kind, _| kind == :keyrest }
          if (needed - locals.keys).any? || (!any && (locals.keys - declared).any?)
            raise ActionView::StrictLocalsError.new(argument_error, @current_template)
          end
          raise
        end
      else
        public_send(method, locals, buffer, &block)
      end
    ensure
      @output_buffer, @virtual_path, @current_template = _old_output_buffer, _old_virtual_path, _old_template
    end
  end
end

# RuBEAM: the formats a view may have are every type there is, unless the
# application sets its own. Rails keeps a copy of the list, which a callback
# changes when a type is registered (action_dispatch.rb), remembering the last
# one in a local variable: a block that runs later has a copy of that. Read from
# the list itself, there's no copy to keep up, and Rails adds no callback.
module ActionView
  class Base
    class << self
      def default_formats
        # (set to nil, it's nil, as in Rails)
        return @default_formats if defined?(@default_formats)
        ::Mime.symbols if defined?(::Mime)
      end
    end
  end
end

# RuBEAM: each page makes a view, which asks its controller whether it has a request and
# a form builder, and rendering sets two variables back in an `ensure` that change only
# for a page rendered with `formats:` of its own (3 us of both). The form builder is asked
# for by the forms that want it (helpers/form_helper.after.rb).
module ActionView
  class Base
    def assign_controller(controller)
      return super unless controller

      @_controller = controller
      @_request = controller.request if controller.respond_to?(:request)
      @_config = nil
    end

    # (the variables in one write; Rails' way for names given from outside)
    alias_method :__rails_assign, :assign

    def assign(new_assigns) # :nodoc:
      return __rails_assign(new_assigns) unless __native__(:View, :assign, self, new_assigns)

      @_assigns = new_assigns
    end

    alias_method :__rails_in_rendering_context, :in_rendering_context

    def in_rendering_context(options, &block)
      return __rails_in_rendering_context(options, &block) if options[:formats]

      yield @view_renderer
    end
  end
end

# What a template wrote with `<%= %>` that the native couldn't: an object with its own to_s
# (RuBEAM.Views.add_expression).
module ActionView
  class Base
    def __out(buffer, value) = buffer << value # :nodoc:
  end
end
