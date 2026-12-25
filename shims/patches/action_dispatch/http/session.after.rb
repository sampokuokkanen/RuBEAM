
# RuBEAM: the session is one object for the middleware that saves it, the
# controller and its views (see RuBEAM::Holder), and so are its options
# (`request.session_options[:skip] = true`).
require "rubeam/holder"

module ActionDispatch
  module Http
    class Session
      include RuBEAM::Holder

      class Options
        include RuBEAM::Holder
      end
    end
  end
end
