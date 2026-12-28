# RuBEAM: Rails runs the action on a thread that shares its response with the
# request's, which sends each piece as it's written. A thread here has a copy:
# nothing it wrote would arrive. So the action runs where it is, and what it writes
# is sent when it returns, as every body is.
require "rubeam/holder"

module ActionController
  module Live
    def process(name)
      super(name)
    rescue => e
      raise unless @_response.committed?

      # (as Rails: the client has the start of the response already)
      begin
        @_response.stream.write(ActionView::Base.streaming_completion_on_exception) if request.format == :html
        @_response.stream.call_on_error
      rescue => exception
        log_error(exception)
      ensure
        log_error(e)
        @_response.stream.close
      end
    ensure
      @_response.commit!
    end

    # (send_stream yields it: one object for the block and the response)
    class Buffer
      include RuBEAM::Holder

      # (Rails': a queue the other thread takes the pieces from)
      def initialize(response)
        super(response, [])
        @error_callback = nil
        @ignore_disconnect = false
      end

      def write(string)
        unless @response.committed?
          @response.headers["Cache-Control"] ||= "no-cache"
          @response.delete_header "Content-Length"
        end
        super(string)
      end

      # (a stream: Rack::ETag and the like leave it alone, as they do a queue)
      def respond_to?(method, include_private = false) = method != :to_ary && super

      def close = super()
      def abort = nil
      def connected? = true
      def call_on_error = @error_callback&.call

      private
        def each_chunk(&block) = @buf.each(&block)
    end

    class SSE
      def initialize(stream, options = {})
        raise NotImplementedError, "ActionController::Live::SSE isn't supported by RuBEAM: what an action writes is sent when it returns, so events would arrive together at its end, or never. Send them over Action Cable"
      end
    end
  end
end
