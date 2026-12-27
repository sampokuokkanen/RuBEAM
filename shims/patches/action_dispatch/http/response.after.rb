
# RuBEAM: Rails aliases these to Rack's methods before Http::Cache::Response
# replaces them; an alias of an included method finds the replacement here.
# The response is one object for the controller, its callbacks and the body.
require "rubeam/holder"

module ActionDispatch
  class Response
    include RuBEAM::Holder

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

# RuBEAM: a page's content type is set once, from the same few types: the header
# made of one, and its two parts, are kept by the type and the charset (5 us -> 1).
# Not for a type given with parameters, or one that isn't registered: those can be
# any number.
module ActionDispatch
  class Response
    alias_method :__rails_content_type=, :content_type=

    def content_type=(content_type)
      return self.__rails_content_type = content_type unless String === content_type && get_header(CONTENT_TYPE).nil?

      key = [content_type, self.class.default_charset]
      found = __native__(:Memo, :get, :content_type, key)
      if found == :__missing__
        self.__rails_content_type = content_type
        header = get_header(CONTENT_TYPE)
        if header == @parsed_content_type_raw && Mime.lookup_by_string.key?(content_type)
          __native__(:Memo, :put, :content_type, key, [header, @parsed_content_type])
        end
      else
        set_header(CONTENT_TYPE, found[0])
        @parsed_content_type_raw = found[0]
        @parsed_content_type = found[1]
      end
    end
  end
end
