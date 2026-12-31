# RuBEAM: one encoder is handed from method to method, each adding to it, so it's an object with an
# identity. Its buffer has no mark that it's binary (a string that's valid UTF-8 is text here), so
# numbers are added as packed bytes, and the buffer is cut by bytes. (The gem's `buf = @buffer` is
# another name for the buffer in Ruby, and a copy here.)
require "rubeam/holder"

module Aws
  module Cbor
    class Encoder
      include RuBEAM::Holder

      def add_counted_map
        start = @buffer.bytesize
        @buffer << [MAJOR_TYPE_MAP].pack("C")
        count = yield
        entries = @buffer.byteslice(start + 1..)
        @buffer = @buffer.byteslice(0, start)
        start_map(count)
        @buffer << entries
      end

      private

      def head(major_type, value)
        raise Error, "Value is too large to encode: #{value}" if value < 0 || value >= MAX_INTEGER

        @buffer <<
          if value < 24
            [major_type + value].pack("C")
          elsif value < 256
            [major_type + 24, value].pack("CC")
          elsif value < 65_536
            [major_type + 25, value].pack("Cn")
          elsif value < 4_294_967_296
            [major_type + 26, value].pack("CN")
          else
            [major_type + 27, value].pack("CQ>")
          end
      end

      def add_auto_float(value)
        single = [value].pack("g")
        return add_float(value) if value.nan? || single.unpack1("g") == value
        add_double(value)
      end

      def bignum_to_bytes(value) = value.digits(256).reverse.pack("C*")

      public :add_auto_float
    end
  end
end
