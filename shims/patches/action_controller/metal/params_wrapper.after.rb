# RuBEAM: Rails merges the wrapped parameters (`{"title": "x"}` posted as JSON is
# `params[:post]` too) into the Hashes the request answers with, in place. Those are
# values here: the request is given the merged ones.
module ActionController
  module ParamsWrapper
    private
      def _perform_parameter_wrapping
        sent = request.request_parameters
        wrapped = _wrap_parameters(sent)
        filtered = request.filtered_parameters
        wrapped_filtered = _wrap_parameters(filtered.slice(*sent.keys))
        parameters = request.parameters.merge(wrapped)

        request.request_parameters = sent.merge(wrapped)
        request.set_header("action_dispatch.request.parameters", parameters)
        request.__filtered_parameters = filtered.merge(wrapped_filtered)
      end
  end
end
