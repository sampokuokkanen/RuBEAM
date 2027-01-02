# RuBEAM: objects are values. Response's default writer is a bound Method of
# self (`@writer = self.method(:append)`), which would append to a copy of the
# response; here the default writer appends to the response itself.
module Rack
  class Response
    def write(chunk)
      buffered_body!
      default_writer? ? append(chunk.to_s) : @writer.call(chunk.to_s)
    end

    def default_writer? = @writer.is_a?(Method) && @writer.name == :append

    module Helpers
      protected

      def buffered_body!
        if @buffered.nil?
          if @body.is_a?(Array)
            @body = @body.compact
            @length = @body.sum { |part| part.bytesize }
            @buffered = true
          elsif @body.respond_to?(:each)
            body = @body
            @body = Array.new
            @buffered = true

            body.each do |part|
              if default_writer?
                append(part.to_s)
              else
                @writer.call(part.to_s)
              end
            end

            body.close if body.respond_to?(:close)
          else
            @buffered = false
          end
        end

        return @buffered
      end
    end
  end
end

# (the array of values read from the headers is a copy: `header << value` on it,
# for the third cookie of a response, was lost)
module Rack
  class Response
    module Helpers
      def add_header(key, value)
        raise ArgumentError unless key.is_a?(String)
        return get_header(key) if value.nil?

        value = value.to_s
        header = get_header(key)
        set_header(key, header ? [*header, value] : value)
      end
    end
  end
end

# A response is made of another's headers wherever a middleware adds something (the cookies, for each page with a session):
# Rack sets them one by one in new ones. Headers that are Rack's are copied as they are: that's what comes of it.
module Rack
  class Response
    def initialize(body = nil, status = 200, headers = {})
      @status = status.to_i
      raise ArgumentError, "Headers must be a Hash!" unless headers.is_a?(Hash)

      if headers.instance_of?(Headers)
        @headers = headers.dup
      else
        @headers = Headers.new
        headers.each { |k, v| @headers[k] = v }
      end
      @writer = method(:append)
      @block = nil

      if body.nil?
        @body = []
        @buffered = true
        @length = nil
      elsif body.respond_to?(:to_str)
        @body = [body]
        @buffered = true
        @length = body.to_str.bytesize
      else
        @body = body
        @buffered = nil
        @length = nil
      end

      yield self if block_given?
    end
  end
end
