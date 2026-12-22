
# Corundum: a controller is one object for its callbacks, its instrumentation
# blocks and its views (see Corundum::Holder), as in Ruby.
require "corundum/holder"

module ActionController
  class Metal
    include Corundum::Holder
  end
end

# `headers["Location"] = url` in a controller changes the response's headers: the
# value read through `headers` goes back there.
module ActionController
  class Metal
    def __back_headers=(value)
      @_response.__headers = value
    end
  end
end

# The session middleware asks the controller to put the CSRF token in the session
# when the response comes back, finding it in `env`. What the app put there isn't
# in the middleware's `env` (a value), so the controller does it, as it does with
# the flash.
module ActionController
  class Metal
    def dispatch(name, request, response) # :nodoc:
      set_request!(request)
      set_response!(response)
      process(name)
      request.commit_flash
      request.commit_csrf_token if request.has_header?("action_controller.csrf_token") && request.session.enabled?
      to_a
    end
  end
end
