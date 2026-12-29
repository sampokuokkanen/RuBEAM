# RuBEAM: only a request with a content type has parameters to wrap: asked first, not
# from inside a method of its own with a rescue. And the wrapped ones go into the hashes
# that `parameters`, `request_parameters` and `filtered_parameters` return, which here are
# copies (`params[:post]` was missing for a JSON request): the request is given them back.
module ActionController
  module ParamsWrapper
    private
      def process_action(*)
        _perform_parameter_wrapping if request.has_content_type? && _wrapper_enabled?
        super
      end

      def _perform_parameter_wrapping
        given = request.request_parameters
        wrapped = _wrap_parameters(given)
        filtered = _wrap_parameters(request.filtered_parameters.slice(*given.keys))
        request.__wrapped_parameters(wrapped, filtered)
      end
  end
end
