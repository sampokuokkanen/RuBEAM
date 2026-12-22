# Corundum: objects are values. Response's default writer is a bound Method of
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
