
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
# made of one, and its two parts, are kept by the type and the charset (5 us -> 0.4).
# Not for a type given with parameters, or one that isn't registered: those can be
# any number.
module ActionDispatch
  class Response
    alias_method :__rails_content_type=, :content_type=

    def content_type=(content_type)
      return self.__rails_content_type = content_type unless String === content_type

      charset = self.class.default_charset
      return if __native__(:Response, :type, self, content_type, charset)

      first = get_header(CONTENT_TYPE).nil?
      self.__rails_content_type = content_type
      header = get_header(CONTENT_TYPE)
      if first && header == @parsed_content_type_raw && Mime.lookup_by_string.key?(content_type)
        __native__(:Response, :keep_type, content_type, charset, header, @parsed_content_type)
      end
    end

    # (RuBEAM::Native::Response.add: `name` in lower case)
    def __add_header(name, value) = __native__(:Response, :add, self, name, value) # :nodoc:
  end
end

# RuBEAM: every response starts as the same one: the application's default headers
# copied one by one (each name looked up in Rack's list of them), and a
# Cache-Control taken apart that nearly always isn't there. The headers made of the
# default ones are kept with them, on the class: they're a value, so a response that
# changes its own changes no other's. So is the rest of an empty response's state, and
# a new one starts with a copy of it (3.3 us -> 0.75).
module ActionDispatch
  class Response
    class << self
      alias_method :__rails_create, :create

      def create(status = 200, headers = {}, body = [], default_headers: self.default_headers)
        return __rails_create(status, headers, body, default_headers: default_headers) unless headers.empty? && (Hash === default_headers || default_headers.nil?)

        kept = @__default_headers
        unless kept && kept[0] == default_headers
          # (only the class's: each write makes the VM look through every process)
          return __rails_create(status, headers, body, default_headers: default_headers) unless default_headers == self.default_headers

          made = __rails_create(200, {}, [], default_headers: default_headers)
          # (a class with an initialize of its own runs it each time)
          blank = __native__(:Response, :blank, made) if instance_method(:initialize).owner == ActionDispatch::Response
          kept = [default_headers, made.headers, !made._cache_control.nil?, blank]
          @__default_headers = kept
        end
        if kept[3]
          response = __native__(:Response, :like, kept[3])
          response.status = status unless status == 200
          response.body = body
          return response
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

# RuBEAM: sending a response takes its lock, for a streaming action's thread, and asks its
# headers one by one for what a page rarely has (a Cache-Control, an ETag, a Last-Modified).
# Here an action runs in one thread (action_controller/metal/live.after.rb), so there's
# nothing to lock, and the headers are gone through once.
module ActionDispatch
  class Response
    def commit!
      before_committed
      @committed = true
    end

    def sending!
      before_sending
      @sending = true
    end

    def sent!
      @sent = true
    end

    def sending? = @sending
    def committed? = @committed
    def sent? = @sent

    # (Hash#to_hash is the hash itself, here a Rack::Headers)
    def to_a
      commit!
      rack_response @status, @headers
    end
    alias prepare! to_a

    alias_method :__rails_before_committed, :before_committed

    def before_committed
      return if @committed || (@cache_control.empty? && __native__(:Response, :settled, @headers, @status))

      __rails_before_committed
    end
    private :before_committed, :__rails_before_committed
  end
end

# RuBEAM: a finished body is asked whether it is an array by the server and by each
# middleware that would read it, which asked the response, its stream and the array in
# turn (2 us). (A body with a list of its own is all a page has: `build_buffer`'s.)
module ActionDispatch
  class Response
    class Buffer
      alias_method :__rails_respond_to?, :respond_to?

      def respond_to?(method, include_private = false)
        method == :to_ary && Array === @buf || __rails_respond_to?(method, include_private)
      end

      def __page? = Array === @buf # :nodoc:
    end

    class RackBody
      alias_method :__rails_respond_to?, :respond_to?

      def respond_to?(method, include_private = false)
        if method == :to_ary || method == :to_path
          stream = @response.stream
          return method == :to_ary if stream.instance_of?(Buffer) && stream.__page?
        end
        __rails_respond_to?(method, include_private)
      end

      # (closing a page's stream does nothing: Buffer#abort)
      def close
        @response.abort unless @response.stream.instance_of?(Buffer)
      end
    end
  end
end
