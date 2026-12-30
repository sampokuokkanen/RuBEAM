# Zlib (a C extension in CRuby), on OTP's :zlib: one-shot deflate/inflate,
# gzip/gunzip and the checksums; streams and gzip files written piece by piece.
require "rubeam/holder"
require "stringio"

module Zlib
  class Error < StandardError; end
  class DataError < Error; end
  class BufError < Error; end
  class StreamError < Error; end
  class NeedDict < Error; end

  NO_COMPRESSION = 0
  BEST_SPEED = 1
  BEST_COMPRESSION = 9
  DEFAULT_COMPRESSION = -1
  BINARY = 0
  ASCII = 1
  TEXT = 1
  UNKNOWN = 2
  NO_FLUSH = 0
  SYNC_FLUSH = 2
  FULL_FLUSH = 3
  FINISH = 4
  MAX_WBITS = 15
  DEF_MEM_LEVEL = 8
  MAX_MEM_LEVEL = 9
  DEFAULT_STRATEGY = 0
  FILTERED = 1
  HUFFMAN_ONLY = 2

  # Compresses or expands piece by piece. Belongs to the thread that made it.
  class ZStream
    include RuBEAM::Holder

    attr_reader :total_in, :total_out

    def closed? = @stream.nil?
    alias ended? closed?

    def close
      ready!
      __native__(:Zlib, :close_stream, @stream)
      @stream = nil
    end
    alias end close

    %i[finished? stream_end? avail_in avail_out avail_out= flush_next_in flush_next_out adler data_type set_dictionary params sync sync_point?].each do |name|
      define_method(name) { |*| raise NotImplementedError, "Zlib::ZStream##{name} isn't supported under RuBEAM yet" }
    end

    private
      def start(stream)
        @stream = stream
        @done = false
        @total_in = @total_out = 0
        @waiting = "".b
      end

      def ready! = @stream || raise(Error, "stream is not ready")

      def string(data)
        return data if data.is_a?(String)
        raise TypeError, "no implicit conversion of #{data.class} into String" unless data.respond_to?(:to_str)
        data.to_str
      end

      # what << left, and this
      def given(out)
        @total_out += out.bytesize
        out = @waiting + out
        @waiting = "".b
        out
      end
  end

  class Deflate < ZStream
    def self.deflate(data, level = DEFAULT_COMPRESSION) = __native__(:Zlib, :deflate, data.to_s, level)

    def initialize(level = nil, wbits = nil, mem_level = nil, strategy = nil)
      raise NotImplementedError, "RuBEAM's Zlib::Deflate has the default strategy only" unless strategy.nil? || strategy == DEFAULT_STRATEGY
      @how = [level, wbits || MAX_WBITS, mem_level || DEF_MEM_LEVEL]
      raise StreamError, "stream error" unless level.nil? || (level >= -1 && level <= 9)
      start(__native__(:Zlib, :open_deflate, *@how))
    end

    # (nil is the end of it)
    def deflate(data, flush = NO_FLUSH)
      ready!
      flush = FINISH if data.nil?
      data = data.nil? ? "" : string(data)
      raise StreamError, "stream error" if @done && !data.empty?
      @total_in += data.bytesize
      out = given(@done ? "".b : __native__(:Zlib, :deflate_part, @stream, data, flush))
      @done = true if flush == FINISH
      return out unless block_given?
      yield out unless out.empty?
      nil
    end

    def <<(data)
      @waiting = deflate(data)
      self
    end

    def flush(how = SYNC_FLUSH, &) = how == NO_FLUSH ? "".b : deflate("", how, &)
    def finish(&) = deflate("", FINISH, &)

    def reset
      ready!
      __native__(:Zlib, :close_stream, @stream)
      start(__native__(:Zlib, :open_deflate, *@how))
      nil
    end
  end

  class Inflate < ZStream
    def self.inflate(data) = __native__(:Zlib, :inflate, data.to_s)

    def initialize(wbits = nil)
      @wbits = wbits || MAX_WBITS
      start(__native__(:Zlib, :open_inflate, @wbits))
    end

    # (with a block, in pieces: what a few bytes expand to needn't fit in memory)
    # What follows the stream's end counts in total_in, and is left out.
    def inflate(data, buffer: nil)
      ready!
      raise NotImplementedError, "Zlib::Inflate#inflate(buffer:) would change a copy of it under RuBEAM: use what inflate returns" if buffer
      raise NotImplementedError, "RuBEAM's Zlib::Inflate can't go on once finish has raised: reset it" if @stopped && data && !data.empty?
      last = data.nil?
      data = last ? "" : string(data)
      first = @total_in == 0
      @total_in += data.bytesize
      out = "".b
      loop do
        break if @done
        part, more = __native__(:Zlib, :inflate_part, @stream, data, first)
        part = given(part)
        if block_given?
          yield part unless part.empty?
        else
          out << part
        end
        break unless more
        data = ""
      end
      finish if last
      block_given? ? nil : out
    end

    def <<(data)
      @waiting = inflate(data)
      self
    end

    def finish
      ready!
      unless @done
        @done = !@stopped && __native__(:Zlib, :inflated, @stream)
        @stopped = !@done
        raise BufError, "buffer error" if @stopped
      end
      out = given("".b)
      return out unless block_given?
      yield out unless out.empty?
      nil
    end

    def reset
      ready!
      __native__(:Zlib, :close_stream, @stream)
      start(__native__(:Zlib, :open_inflate, @wbits))
      @stopped = false
      nil
    end
  end

  class GzipFile
    class Error < Zlib::Error; end
    class NoFooter < Error; end
    class CRCError < Error; end
    class LengthError < Error; end

    # (one object, however many hold it: its place in the stream)
    include RuBEAM::Holder

    attr_reader :orig_name, :comment, :level

    def self.wrap(*args, **options)
      gz = new(*args, **options)
      return gz unless block_given?
      begin
        yield gz
      ensure
        gz.close unless gz.closed?
      end
    end

    def mtime = Time.at(@mtime || 0)
    def closed? = @io.nil?
    def to_io = @io
    def sync = false
    def os_code = 3

    def close
      io = finish
      io.close if io.respond_to?(:close)
      io
    end

    private
      def open!
        raise Error, "closed gzip stream" if @io.nil?
      end
  end

  # Compresses as it's written to (what Rack::Deflater sends), to an object
  # with a `write`. Belongs to the thread that made it.
  class GzipWriter < GzipFile
    def self.open(path, level = nil, strategy = nil, &block) = wrap(File.open(path, "wb"), level, strategy, &block)

    def initialize(io, level = nil, _strategy = nil, **_options)
      @io = io
      @level = level || DEFAULT_COMPRESSION
      @stream = __native__(:Zlib, :open_deflate, @level, -MAX_WBITS, DEF_MEM_LEVEL)
      @crc = 0
      @size = 0
    end

    def mtime=(time)
      raise GzipFile::Error, "header is already written" if @begun
      @mtime = time.to_i
    end

    def orig_name=(name)
      raise GzipFile::Error, "header is already written" if @begun
      @orig_name = name
    end

    def comment=(text)
      raise GzipFile::Error, "header is already written" if @begun
      @comment = text
    end

    def write(*parts)
      parts.sum do |part|
        text = part.to_s
        open!
        head
        @crc = Zlib.crc32(text, @crc)
        @size += text.bytesize
        send_out(__native__(:Zlib, :deflate_part, @stream, text, NO_FLUSH))
        text.bytesize
      end
    end

    def <<(text)
      write(text)
      self
    end

    def print(*parts)
      parts.each { |part| write(part) }
      nil
    end

    def puts(*lines)
      out = StringIO.new
      out.puts(*lines)
      write(out.string)
      nil
    end

    def printf(...)
      write(format(...))
      nil
    end

    def putc(char)
      write(char.is_a?(Integer) ? (char & 255).chr : char.to_s[0])
      char
    end

    def pos = @size
    def tell = @size

    def flush(how = SYNC_FLUSH)
      open!
      head
      send_out(__native__(:Zlib, :deflate_part, @stream, "", how)) unless how == NO_FLUSH
      @io.flush if @io.respond_to?(:flush)
      self
    end

    # the rest of it; the object written to is left open
    def finish
      open!
      head
      send_out(__native__(:Zlib, :deflate_part, @stream, "", FINISH) + [@crc, @size & 0xffffffff].pack("VV"))
      __native__(:Zlib, :close_stream, @stream)
      io = @io
      @io = nil
      io
    end

    private
      def head
        return if @begun
        @begun = true
        @mtime ||= Time.now.to_i
        flags = (@orig_name ? 8 : 0) | (@comment ? 16 : 0)
        extra = @level == BEST_SPEED ? 4 : @level == BEST_COMPRESSION ? 2 : 0
        send_out([0x1f, 0x8b, 8, flags, @mtime, extra, 3].pack("CCCCVCC") + (@orig_name ? "#{@orig_name}\0".b : "") + (@comment ? "#{@comment}\0".b : ""))
      end

      def send_out(bytes)
        @io.write(bytes) unless bytes.empty?
      end
  end

  # Reads what's compressed in an object with a `read`: all of it, the first
  # time it's asked for
  class GzipReader < GzipFile
    include Enumerable

    def self.open(path, &block) = wrap(File.open(path, "rb"), &block)
    def self.zcat(io) = new(io).read

    def initialize(io, **_options)
      @io = io
      data = io.read.to_s
      raise GzipFile::Error, "not in gzip format" unless data.b.start_with?("\x1F\x8B".b)
      flags, @mtime, extra = data.byteslice(3, 7).unpack("CVC")
      @level = extra == 4 ? BEST_SPEED : extra == 2 ? BEST_COMPRESSION : DEFAULT_COMPRESSION
      at = 10
      at += 2 + data.byteslice(at, 2).unpack1("v") if flags & 4 != 0
      @orig_name, at = name_at(data, at) if flags & 8 != 0
      @comment, at = name_at(data, at) if flags & 16 != 0
      @text = StringIO.new(Zlib.gunzip(data))
    end

    def read(*args)
      open!
      @text.read(*args)
    end

    def gets(*args) = @text.gets(*args)
    def readline(*args) = gets(*args) || raise(EOFError, "end of file reached")
    def readlines(*args) = @text.readlines(*args)
    def getc = @text.getc
    def getbyte = @text.getbyte
    def eof? = @text.eof?
    def eof = eof?
    def pos = @text.pos
    def tell = pos
    def rewind = @text.rewind

    def each_line(*args, &block)
      return readlines(*args).each unless block
      readlines(*args).each(&block)
      self
    end
    alias each each_line

    def each_byte(&block)
      read.each_byte(&block)
      self
    end

    def finish
      open!
      io = @io
      @io = nil
      io
    end

    private
      def name_at(data, at)
        length = data.byteslice(at, data.bytesize).b.index("\0".b)
        [data.byteslice(at, length), at + length + 1]
      end
  end

  def self.deflate(data, level = DEFAULT_COMPRESSION) = Deflate.deflate(data, level)
  def self.inflate(data) = Inflate.inflate(data)
  def self.gzip(data, level: nil, strategy: nil) = __native__(:Zlib, :gzip, data.to_s, level)
  def self.gunzip(data) = __native__(:Zlib, :gunzip, data.to_s)
  def self.crc32(data = "", crc = 0) = __native__(:Zlib, :crc32, data.to_s, crc)
  def self.adler32(data = "", adler = 1) = __native__(:Zlib, :adler32, data.to_s, adler)
end
