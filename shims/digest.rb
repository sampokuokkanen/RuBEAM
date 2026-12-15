# `require "digest"` for Corundum, on OTP's :crypto (Corundum::Native::Digest).
# A digest object is a value: `d << "x"` rebinds d.
module Digest
  class Base
    def self.algo = raise(NotImplementedError, "abstract digest")
    def self.digest(data) = __native__(:Digest, :digest, algo, data.to_s)
    def self.hexdigest(data) = __native__(:Digest, :hexdigest, algo, data.to_s)
    def self.base64digest(data) = __native__(:Digest, :base64, digest(data))
    def self.file(path) = new.update(File.binread(path))

    def initialize(data = nil)
      @buf = data.to_s
    end

    def update(data)
      @buf = @buf + data.to_s
      self
    end

    def <<(data) = update(data)

    def reset
      @buf = ""
      self
    end

    def digest(data = nil) = self.class.digest(data.nil? ? @buf : data)
    def hexdigest(data = nil) = self.class.hexdigest(data.nil? ? @buf : data)
    def base64digest(data = nil) = self.class.base64digest(data.nil? ? @buf : data)
    def to_s = hexdigest
    def digest_length = __native__(:Digest, :length, self.class.algo)
    def length = digest_length
    def size = digest_length
    def block_length = __native__(:Digest, :block_length, self.class.algo)
    def name = self.class.algo.upcase
    def ==(other) = other.is_a?(String) ? hexdigest == other : (other.is_a?(Base) && digest == other.digest)
  end

  class Class < Base; end

  class MD5 < Base
    def self.algo = "md5"
  end

  class SHA1 < Base
    def self.algo = "sha1"
  end

  class SHA256 < Base
    def self.algo = "sha256"
  end

  class SHA384 < Base
    def self.algo = "sha384"
  end

  class SHA512 < Base
    def self.algo = "sha512"
  end

  def self.hexencode(s) = __native__(:Digest, :hex, s)
end
