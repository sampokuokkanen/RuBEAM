
# RuBEAM: a controller is one object for its callbacks, its instrumentation
# blocks and its views (see RuBEAM::Holder), as in Ruby.
require "rubeam/holder"

module ActionController
  class Metal
    include RuBEAM::Holder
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
      request.commit_csrf_token if request.has_header?("action_controller.csrf_token") && (!(session = request.session).respond_to?(:enabled?) || session.enabled?)
      if left = request.get_header("rubeam.left_env")
        left.env = request.env
      end
      to_a
    end
  end
end

# RuBEAM: a controller with middleware of its own is rare, and its stack was asked
# through Enumerable#any?, with a block, for each request (1 us).
module ActionController
  class Metal
    class << self
      alias_method :__rails_dispatch, :dispatch

      def dispatch(name, req, res) # :nodoc:
        return __rails_dispatch(name, req, res) unless middleware_stack.middlewares.empty?

        new.dispatch(name, req, res)
      end
    end
  end
end
