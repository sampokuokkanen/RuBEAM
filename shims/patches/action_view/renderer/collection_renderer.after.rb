# Corundum: a collection rendered into one buffer, with a template compiled with
# the program (Corundum::Views), does per item only what changes: the locals and
# the call of the template's method. Template#render and Base#_run did the rest
# again for every item (the instrumentation check, compile!, strict locals,
# keyword arguments, saving and restoring three of the view's ivars): most of an
# empty partial's 5.5 µs a row. Anything else is rendered as Rails does it.
module ActionView
  class CollectionRenderer
    alias_method :__rails_collection_into_buffer, :collection_into_buffer

    def collection_into_buffer(view, template, collection, spacer, &block)
      if block || !spacer.body.empty? || !Corundum::Views::METHODS.key?(template.identifier) ||
          ActiveSupport::Notifications.notifier.listening?("!render_template.action_view")
        return __rails_collection_into_buffer(view, template, collection, spacer, &block)
      end
      return RenderedCollection.empty(@lookup_context.formats.first) if collection.size == 0

      template.send(:compile!, view)
      buffer = OutputBuffer.new
      begin
        view.__corundum_run_collection(template.method_name, template, buffer, collection, @locals, PartialIteration.new(collection.size))
      rescue => e
        template.send(:handle_render_error, e)
      end
      build_rendered_template(buffer.to_s, template)
    end
  end
end

module ActionView
  class Base
    # Base#_run for every item of a collection (see above), its ivars set once
    def __corundum_run_collection(method, template, buffer, collection, locals, iteration) # :nodoc:
      _old_output_buffer, _old_virtual_path, _old_template = @output_buffer, @virtual_path, @current_template
      @current_template = template
      @output_buffer = buffer
      collection.each_with_info do |object, (_path, as, counter, iter)|
        locals[as] = object
        locals[counter] = iteration.index
        locals[iter] = iteration
        public_send(method, locals, buffer)
        iteration.iterate!
      end
    ensure
      @output_buffer, @virtual_path, @current_template = _old_output_buffer, _old_virtual_path, _old_template
    end
  end
end
