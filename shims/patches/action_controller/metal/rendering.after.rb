
# RuBEAM: most responses have no Vary yet: the request's headers are the whole of
# it, with nothing to split, strip and compare them with.
module ActionController
  module Rendering
    private
      alias_method :__rails_set_vary_header, :_set_vary_header

      def _set_vary_header
        response = self.response
        return __rails_set_vary_header if response.has_header?("Vary")

        vary = request.__vary
        response.set_header("Vary", vary) if vary
      end
  end
end
