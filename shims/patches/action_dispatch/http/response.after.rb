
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

# RuBEAM: every response starts as the same one: the application's default headers
# copied one by one (each name looked up in Rack's list of them), and a
# Cache-Control taken apart that nearly always isn't there. The headers made of the
# default ones are kept with them, on the class: they're a value, so a response that
# changes its own changes no other's.
module ActionDispatch
  class Response
    class << self
      alias_method :__rails_create, :create

      def create(status = 200, headers = {}, body = [], default_headers: self.default_headers)
        return __rails_create(status, headers, body, default_headers: default_headers) unless headers.empty? && Hash === default_headers

        kept = @__default_headers
        unless kept && kept[0] == default_headers
          # (only the class's: each write makes the VM look through every process)
          return __rails_create(status, headers, body, default_headers: default_headers) unless default_headers == self.default_headers

          made = __rails_create(200, {}, [], default_headers: default_headers)
          kept = [default_headers, made.headers, !made._cache_control.nil?]
          @__default_headers = kept
        end
        response = new(status, nil, body)
        response.__start_with(kept[1], kept[2])
        response
      end
    end

    def __start_with(headers, cache_control) # :nodoc:
      self.__headers = headers
      prepare_cache_control! if cache_control
    end

    alias_method :__rails_cache_control_headers, :cache_control_headers

    def cache_control_headers
      @headers.empty? || !_cache_control ? {} : __rails_cache_control_headers
    end
    private :cache_control_headers, :__rails_cache_control_headers

    # (the body of nearly every page: no lock to take here, and nothing to ask it)
    alias_method :__rails_body=, :body=

    def body=(body)
      if Array === body
        @stream = build_buffer(self, body)
      else
        self.__rails_body = body
      end
    end
  end
end
