# (see redis_client.after.rb: what's read ahead belongs to the connection)
require "rubeam/holder"

class RedisClient
  class RubyConnection
    class BufferedIO
      include RuBEAM::Holder

      alias __fill_buffer fill_buffer

      private
        # RuBEAM: one read that waits for the answer. The gem asks for what's there, is told
        # to wait, waits, and asks again: for a TCP socket that's a read of its own each time.
        def fill_buffer(strict, size = @chunk_size)
          return __fill_buffer(strict, size) unless @io.is_a?(BasicSocket)

          remaining = size
          if @offset >= @buffer.bytesize
            @offset -= @buffer.bytesize
            @buffer = ""
          end

          loop do
            data = @io.__read_within([remaining, @chunk_size].max, @blocking_reads ? nil : @read_timeout)
            raise EOFError if data.nil?
            if data == :wait_readable
              raise ReadTimeoutError, "Waited #{@read_timeout} seconds" unless @blocking_reads
              next
            end

            @buffer += data.force_encoding(ENCODING)
            remaining -= data.bytesize
            return if !strict || remaining <= 0
          end
        end
    end
  end
end
