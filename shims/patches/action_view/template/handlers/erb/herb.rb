# Corundum: templates are compiled with Erubi; Herb (a C extension) isn't here.
module ActionView
  class Template
    module Handlers
      class ERB
        class Herb # :nodoc:
          def initialize(*)
            raise NotImplementedError, "Herb templates aren't supported: use Erubi"
          end
        end
      end
    end
  end
end
