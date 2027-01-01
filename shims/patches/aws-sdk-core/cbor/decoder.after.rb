# RuBEAM: `decode { |decoder| … }` reads on in the block, so a decoder is an object with an identity.
# Its bytes have no mark that they're binary (what's valid UTF-8 is text here): they're counted and
# cut as bytes.
require "rubeam/holder"

module Aws
  module Cbor
    class Decoder
      include RuBEAM::Holder

      def decode
        return nil if @buffer.nil? || @buffer.empty?

        val = block_given? ? yield(self) : decode_item
        return val if @pos == @buffer.bytesize

        raise ExtraBytesError.new(@pos, @buffer.bytesize)
      end

      private

      def take(n_bytes)
        opos = @pos
        @pos += n_bytes
        return @buffer.byteslice(opos, n_bytes) if @pos <= @buffer.bytesize

        raise OutOfBytesError.new(n_bytes, @buffer.bytesize - @pos)
      end

      def peek(n_bytes)
        return @buffer.byteslice(@pos, n_bytes) if (@pos + n_bytes) <= @buffer.bytesize

        raise OutOfBytesError.new(n_bytes, @buffer.bytesize - @pos)
      end
    end
  end
end
