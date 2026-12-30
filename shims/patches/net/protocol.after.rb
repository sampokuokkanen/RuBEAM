# net/http's reader keeps what it has read ahead in @rbuf. As a Holder: the
# connection hands it to each response. Two methods differ from Ruby's:
require "rubeam/holder"

module Net
  class BufferedIO
    include RuBEAM::Holder

    # with positions in bytes (`index` gives characters: strings here are UTF-8)
    # (limit: Ruby 4.1's, the longest header line net/http takes)
    def readuntil(terminator, ignore_eof = false, limit: nil)
      offset = @rbuf_offset
      begin
        until idx = @rbuf.byteindex(terminator, offset)
          raise ReadLimitExceeded, "exceeded the #{limit} byte read limit" if limit && @rbuf.bytesize - @rbuf_offset > limit
          offset = [@rbuf.bytesize - terminator.bytesize + 1, @rbuf_offset].max
          rbuf_fill
          offset = @rbuf_offset if offset > @rbuf.bytesize
        end
        size = idx + terminator.bytesize - @rbuf_offset
        raise ReadLimitExceeded, "exceeded the #{limit} byte read limit" if limit && size > limit
        rbuf_consume(size)
      rescue EOFError
        raise unless ignore_eof
        rbuf_consume
      end
    end
  end

  class BufferedIO
    # what there is, or comes next (EOFError at the end): for a compressed body
    def __some(max)
      rbuf_fill if rbuf_size == 0
      rbuf_consume([max, rbuf_size].min)
    end

    private

    # without giving read_nonblock the buffer under a second name (`tmp = @rbuf`)
    def rbuf_fill
      loop do
        case data = @io.read_nonblock(BUFSIZE, exception: false)
        when :wait_readable
          @io.to_io.wait_readable(@read_timeout) || raise(Net::ReadTimeout.new(@io.to_io))
        when :wait_writable
          @io.to_io.wait_writable(@read_timeout) || raise(Net::ReadTimeout.new(@io.to_io))
        when nil
          raise EOFError, "end of file reached"
        else
          if @rbuf_empty
            @rbuf = data
            @rbuf_offset = 0
            @rbuf_empty = false
          else
            @rbuf << data
          end
          return
        end
      end
    end
  end
end
