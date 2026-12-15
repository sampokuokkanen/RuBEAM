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
