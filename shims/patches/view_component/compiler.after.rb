# RuBEAM: the gem writes render_template_for in a module of its own, as text, with a constant for each template, and
# gives the component that method. Here it's a block that has the templates.
module ViewComponent
  class Compiler
    private

    def define_render_template_for
      @templates.each do |template|
        template.compile_to_component
      end

      @component.silence_redefinition_of_method(:render_template_for)
      templates = @templates
      compiler = self

      @component.define_method(:render_template_for) do |details|
        template = templates.one? ? templates.first : compiler.find_templates_for(details).first
        raise ViewComponent::MissingTemplateError.new(self.class.name, @lookup_context) unless template

        @current_template = template
        if template.inline_call?
          __vc_maybe_escape_html(__send__(template.safe_method_name)) do
            Kernel.warn("WARNING: The #{self.class} component rendered HTML-unsafe output. " \
                          "The output will be automatically escaped, but you may want to investigate.")
          end
        else
          __send__(template.safe_method_name)
        end
      end

      render_method = @component.instance_method(:render_template_for)
      @component.descendants.each do |descendant|
        ancestor_calls = descendant.instance_variable_get(:@__vc_ancestor_calls)
        next unless ancestor_calls

        descendant.instance_variable_set(:@__vc_ancestor_calls, ancestor_calls.map { |call| (call.owner == @component) ? render_method : call })
      end
    end
  end
end
