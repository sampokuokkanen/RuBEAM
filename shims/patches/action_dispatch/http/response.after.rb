
# Corundum: Rails aliases these to Rack's methods before Http::Cache::Response
# replaces them; an alias of an included method finds the replacement here.
# The response is one object for the controller, its callbacks and the body.
require "corundum/holder"

module ActionDispatch
  class Response
    include Corundum::Holder

    # (typed, so @headers stays a Rack::Headers and its calls compile direct)
    #: (Rack::Headers) -> void
    def __headers=(value)
      @headers = value
    end

    def _cache_control = get_header("cache-control")

    def _cache_control=(value)
      set_header("cache-control", value)
    end
  end
end
