
# Corundum: Rails aliases these to Rack's methods before Http::Cache::Response
# replaces them; an alias of an included method finds the replacement here.
module ActionDispatch
  class Response
    def _cache_control = get_header("cache-control")

    def _cache_control=(value)
      set_header("cache-control", value)
    end
  end
end
