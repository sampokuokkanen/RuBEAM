# rubeam: the file is read whole, and its two tables gone through in order. An open file is another
# process here, and an Array's element far in takes a walk to it: a file of 5,000 texts took 700 ms, and 35 so.
module FastGettext
  module GetText
    class MOFile
      def load_from_file(filename)
        @filename = filename
        text = File.binread(filename)
        magic = text.byteslice(0, 4)
        if magic == MAGIC_BIG_ENDIAN
          @little_endian = false
        elsif magic == MAGIC_LITTLE_ENDIAN
          @little_endian = true
        else
          raise InvalidFormat.new("Unknown signature #{magic.dump}")
        end

        long = @little_endian ? "V" : "N"
        revision, count, originals, translations = text.byteslice(4, 16).unpack("#{long}4")
        raise InvalidFormat.new("file format revision #{revision} isn't supported") if revision > 1

        clear
        ids = text.byteslice(originals, count * 8).unpack("#{long}*").each_slice(2).to_a
        texts = text.byteslice(translations, count * 8).unpack("#{long}*").each_slice(2).to_a
        ids.zip(texts) do |id_at, text_at|
          id = text.byteslice(id_at[1], id_at[0])
          str = text.byteslice(text_at[1], text_at[0])
          if id == ""
            @charset = str[/^Content-Type:.*charset=((?:\w|-)+)/i, 1]
            plural = str.match(/^Plural-Forms:\s*nplurals\s*\=\s*(\d*);\s*plural\s*\=\s*([^;]*)\n?/)
            @nplurals = plural ? plural[1] : "1"
            @plural = plural ? plural[2] : "0"
          elsif @charset && @output_charset
            str = convert_encoding(str, id)
          end
          self[convert_encoding(id, id)] = str
        end
        self
      end
    end
  end
end
