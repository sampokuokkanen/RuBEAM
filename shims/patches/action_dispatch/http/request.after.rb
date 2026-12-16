
# Corundum: a request is one object for everybody who holds it (see
# Corundum::Holder): the router sets its parameters and script name, and the
# app it goes to reads them. `request.env` is a copy.
require "corundum/holder"

module ActionDispatch
  class Request
    include Corundum::Holder
  end
end
