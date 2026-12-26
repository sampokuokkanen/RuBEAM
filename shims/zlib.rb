# Zlib (a C extension in CRuby), on OTP's :zlib: one-shot deflate/inflate,
# gzip/gunzip and the checksums.
module Zlib
  class Error < StandardError; end
  class DataError < Error; end
  class BufError < Error; end
  class StreamError < Error; end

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

  STREAMS__ = "Zlib::Deflate and Zlib::Inflate objects (compressing piece by piece) aren't supported under RuBEAM yet: use Zlib.deflate and Zlib.inflate"

  class Deflate
    def self.deflate(data, level = DEFAULT_COMPRESSION) = __native__(:Zlib, :deflate, data.to_s, level)
    def initialize(*) = raise(NotImplementedError, STREAMS__)
  end

  class Inflate
    def self.inflate(data) = __native__(:Zlib, :inflate, data.to_s)
    def initialize(*) = raise(NotImplementedError, STREAMS__)
  end

  class GzipFile
    class Error < Zlib::Error; end
  end

  def self.deflate(data, level = DEFAULT_COMPRESSION) = Deflate.deflate(data, level)
  def self.inflate(data) = Inflate.inflate(data)
  def self.gzip(data, level: nil, strategy: nil) = __native__(:Zlib, :gzip, data.to_s, level)
  def self.gunzip(data) = __native__(:Zlib, :gunzip, data.to_s)
  def self.crc32(data = "", crc = 0) = __native__(:Zlib, :crc32, data.to_s, crc)
  def self.adler32(data = "", adler = 1) = __native__(:Zlib, :adler32, data.to_s, adler)
end
