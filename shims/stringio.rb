# `require "stringio"` for Corundum: an in-memory IO over a string. Reads and
# writes advance the position; like any Corundum object it's a value, so a
# method that reads from or writes to a StringIO passed to it hands the
# advanced one back (inout).
class StringIO
  include Enumerable

  attr_reader :string, :lineno

  def initialize(string = +"", mode = nil)
    @string = string
    @pos = 0
    @lineno = 0
    @closed = false
    @append = mode.to_s.start_with?("a")
  end

  def self.open(string = +"", mode = nil) = new(string, mode)

  def string=(s)
    @string = s
    @pos = 0
    s
  end

  def pos = @pos
  def tell = @pos

  def pos=(n)
    raise Errno::EINVAL, "Invalid argument" if n.negative?
    @pos = n
  end

  def seek(offset, whence = 0)
    @pos = case whence
           when 1, :CUR then @pos + offset
           when 2, :END then @string.bytesize + offset
           else offset
           end
    0
  end

  def rewind
    @pos = 0
    @lineno = 0
    0
  end

  def size = @string.bytesize
  def length = size
  def eof? = @pos >= @string.bytesize
  def eof = eof?

  def read(length = nil, outbuf = nil)
    rest = @string.bytesize - @pos
    if length.nil?
      out = rest > 0 ? @string.byteslice(@pos, rest) : +""
      @pos = @string.bytesize
    elsif rest <= 0
      out = length.zero? ? +"" : nil
    else
      out = @string.byteslice(@pos, length)
      @pos += out.bytesize
    end
    outbuf.replace(out || "") if outbuf
    out
  end

  def read_nonblock(length, outbuf = nil, opts = nil) = readpartial(length, outbuf)

  def readpartial(length, outbuf = nil)
    out = read(length)
    outbuf.replace(out || "") if outbuf
    out || raise(EOFError, "end of file reached")
  end

  def getc
    return nil if eof?
    c = @string.byteslice(@pos, 4).to_s[0]
    @pos += c.bytesize
    c
  end

  def getbyte
    return nil if eof?
    b = @string.getbyte(@pos)
    @pos += 1
    b
  end

  def ungetc(s)
    s = s.chr if s.is_a?(Integer)
    @string = @string.byteslice(0, @pos - s.bytesize).to_s + s + @string.byteslice(@pos, @string.bytesize - @pos).to_s if @pos >= s.bytesize
    @pos -= s.bytesize if @pos >= s.bytesize
    nil
  end

  def gets(sep = "\n", limit = nil, chomp: false)
    return nil if eof?
    rest = @string.byteslice(@pos, @string.bytesize - @pos)
    line = if sep.nil?
             rest
           else
             i = rest.index(sep)
             i.nil? ? rest : rest[0, i + sep.size]
           end
    line = line[0, limit] if limit && limit > 0 && line.size > limit
    @pos += line.bytesize
    @lineno += 1
    chomp && !sep.nil? ? line.chomp(sep) : line
  end

  def readline(*args)
    l = gets(*args)
    raise EOFError, "end of file reached" if l.nil?
    l
  end

  def each_line(sep = "\n")
    lines = []
    while (l = gets(sep))
      lines << l
    end
    lines.each { |l| yield l }
    self
  end

  def each(sep = "\n", &blk) = each_line(sep, &blk)
  def readlines(sep = "\n")
    lines = []
    while (l = gets(sep))
      lines << l
    end
    lines
  end

  def write(*strs)
    data = strs.map(&:to_s).join
    if @append || @pos >= @string.bytesize
      gap = @append ? 0 : @pos - @string.bytesize
      @string = @string + ("\0" * gap) + data
      @pos = @string.bytesize
    else
      before = @string.byteslice(0, @pos).to_s
      after = @string.byteslice(@pos + data.bytesize, @string.bytesize).to_s
      @string = before + data + after
      @pos += data.bytesize
    end
    data.bytesize
  end

  def <<(s)
    write(s)
    self
  end

  def print(*strs) = write(*strs) && nil

  def puts(*strs)
    if strs.empty?
      write("\n")
    else
      strs.flatten.each { |s| write(s.to_s.end_with?("\n") ? s.to_s : "#{s}\n") }
    end
    nil
  end

  def printf(fmt, *args) = write(format(fmt, *args)) && nil
  def putc(c) = write(c.is_a?(Integer) ? c.chr : c.to_s[0]) && c

  def truncate(n)
    @string = n <= @string.bytesize ? @string.byteslice(0, n) : @string + ("\0" * (n - @string.bytesize))
    0
  end

  def close
    @closed = true
    nil
  end

  def close_read = nil
  def close_write = nil
  def closed? = @closed
  def closed_read? = @closed
  def closed_write? = @closed
  def sync = true
  def sync=(v) = v
  def flush = self
  def fsync = 0
  def fileno = nil
  def isatty = false
  def tty? = false
  def binmode = self
  def set_encoding(*) = self
  def external_encoding = Encoding::UTF_8
  def internal_encoding = nil
end
