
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
