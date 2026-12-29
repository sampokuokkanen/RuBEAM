
# RuBEAM: an application has one list of filters, which every request looks up its
# ParameterFilter by. The first list's is kept beside the table: 0.9 us -> 0.2. (Only the
# first: each write of class-level state makes the VM look through every process.)
module ActionDispatch
  module Http
    module FilterParameters
      class << self
        alias_method :__rails_parameter_filter_for, :parameter_filter_for

        def parameter_filter_for(filters) # :nodoc:
          kept = @__first_filter
          # (eql?, as the table's keys: [1.0] == [1], and they filter different names)
          return kept[1] if kept && kept[0].eql?(filters)

          filter = __rails_parameter_filter_for(filters)
          @__first_filter = [filters, filter] unless kept
          filter
        end
      end
    end
  end
end

# (ActionController::ParamsWrapper: parameters added to a request's own, and to the ones
# that go to the log)
module ActionDispatch
  class Request
    def __wrapped_parameters(wrapped, filtered) # :nodoc:
      all = parameters.merge(wrapped)
      posted = request_parameters.merge(wrapped)
      logged = filtered_parameters.merge(filtered)
      set_header("action_dispatch.request.parameters", all)
      set_header("action_dispatch.request.request_parameters", posted)
      @filtered_parameters = logged
    end
  end
end
