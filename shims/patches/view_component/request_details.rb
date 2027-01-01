# frozen_string_literal: true

# RuBEAM: a refinement of ActionView::LookupContext in the gem, which RuBEAM has none of.
# The method has the gem's own prefix, so it can be the class's for everyone.
module ViewComponent
  module RequestDetails
    EMPTY_DETAILS = {}.freeze
  end
end

module ActionView
  class LookupContext
    def vc_requested_details(user_details = ViewComponent::RequestDetails::EMPTY_DETAILS)
      if user_details.empty?
        details_key || ActionView::TemplateDetails::Requested.new(**@details)
      else
        details, from_cache = detail_args_for(user_details)
        from_cache || ActionView::TemplateDetails::Requested.new(**details)
      end
    end
  end
end
