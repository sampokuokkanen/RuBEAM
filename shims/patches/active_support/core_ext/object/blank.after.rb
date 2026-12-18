# Corundum: String#blank? without its fallback for strings in other encodings
# (`rescue Encoding::CompatibilityError` → `ENCODED_BLANKS[encoding]`). A string
# here is UTF-8 or binary, and a binary one that isn't ASCII has no whitespace
# beyond ASCII's, which the byte scan settles. The lookup in a Concurrent::Map
# made the compiler count blank? as changing the string (its result is untyped,
# and some match? changes its argument), so every method calling `x.blank?`
# stored x back.
class String
  #: () -> bool
  def blank?
    return true if empty?

    if ascii_only?
      return false if getbyte(0) > 32

      i = 0
      len = bytesize
      while i < len
        byte = getbyte(i)
        return false unless byte == 32 || (byte >= 9 && byte <= 13)
        i += 1
      end
      true
    else
      encoding == Encoding::UTF_8 && BLANK_RE.match?(self)
    end
  end
end
