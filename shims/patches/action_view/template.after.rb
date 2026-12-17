
module ActionView
  class Template
    def self.mime_types_implementation=(implementation)
      Types.implementation = implementation
    end
  end
end

# Corundum: an ERB template of the program's view directories was compiled with
# the program (Corundum.Views) into a method of ActionView::Base: rendering it
# runs that method instead of compiling the source. Its locals are read from
# local_assigns, so it's one method whatever locals it's given.
require "corundum/views"

module ActionView
  class Template
    def strict_locals?
      Corundum::Views::METHODS.key?(@identifier) ? false : strict_locals!
    end
  end
end

module ActionView
  class Template
    private
      def compile!(view)
        return if @compiled

        if (m = Corundum::Views::METHODS[@identifier])
          @method_name = m.to_s
          @compiled_method_container = view.compiled_method_container
          @compiled = true
          return
        end

        # (as Rails)
        @compile_mutex.synchronize do
          return if @compiled

          mod = view.compiled_method_container

          instrument("!compile_template") do
            compile(mod)
          end

          @compiled_method_container = mod
          @compiled = true
        end
      end
  end
end
