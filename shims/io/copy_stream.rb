# IO.copy_stream, loaded where it's called: in Ruby, so that a source or a
# destination that is an object (a StringIO) comes back to the caller read or
# written, as with any argument a method changes.
class IO
  def self.copy_stream(src, dst, length = nil, offset = nil)
    return File.open(src.to_s, "rb") { |f| IO.copy_stream(f, dst, length, offset) } if src.is_a?(String) || (defined?(Pathname) && src.is_a?(Pathname))

    if dst.is_a?(String) || (defined?(Pathname) && dst.is_a?(Pathname))
      out = File.open(dst.to_s, "wb")
      begin
        return __copy_stream(src, out, length, offset)
      ensure
        out.close
      end
    end

    __copy_stream(src, dst, length, offset)
  end

  def self.__copy_stream(src, dst, length, offset)
    src.seek(offset) if offset
    copied = 0
    while length.nil? || copied < length
      part = src.read(length ? [length - copied, 1_048_576].min : 1_048_576)
      break if part.nil? || part.empty?
      dst.write(part)
      copied += part.bytesize
    end
    copied
  end
end
