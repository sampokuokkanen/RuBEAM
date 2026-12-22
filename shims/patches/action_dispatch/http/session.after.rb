
# Corundum: the session is one object for the middleware that saves it, the
# controller and its views (see Corundum::Holder), and so are its options
# (`request.session_options[:skip] = true`).
require "corundum/holder"

module ActionDispatch
  module Http
    class Session
      include Corundum::Holder

      class Options
        include Corundum::Holder
      end
    end
  end
end
