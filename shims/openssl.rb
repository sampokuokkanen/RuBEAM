# `require "openssl"` for Corundum: digests, HMAC and PBKDF2 on OTP's :crypto.
# (Ciphers, keys and certificates aren't provided yet: Cipher is a stub.)
require "digest"

module OpenSSL
  # constant-time comparison of equal-length strings (:crypto.hash_equals)
  def self.fixed_length_secure_compare(a, b)
    raise ArgumentError, "inputs must be of equal length" unless a.bytesize == b.bytesize
    __native__(:Digest, :secure_compare, a, b)
  end

  def self.secure_compare(a, b)
    hashed_a = OpenSSL::Digest.digest("SHA256", a)
    hashed_b = OpenSSL::Digest.digest("SHA256", b)
    fixed_length_secure_compare(hashed_a, hashed_b) && a == b
  end

  class OpenSSLError < StandardError; end

  class Digest
    def self.algo = @algo || raise(OpenSSLError, "abstract digest")
    def self.digest(name_or_data, data = nil) = data.nil? ? __native__(:Digest, :digest, algo, name_or_data.to_s) : __native__(:Digest, :digest, name_or_data, data.to_s)
    def self.hexdigest(name_or_data, data = nil) = data.nil? ? __native__(:Digest, :hexdigest, algo, name_or_data.to_s) : __native__(:Digest, :hexdigest, name_or_data, data.to_s)
    def self.base64digest(name_or_data, data = nil) = __native__(:Digest, :base64, digest(name_or_data, data))

    def initialize(name = nil, data = nil)
      @name = name || self.class.algo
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

    def name = @name.upcase
    def digest = __native__(:Digest, :digest, @name, @buf)
    def hexdigest = __native__(:Digest, :hexdigest, @name, @buf)
    def base64digest = __native__(:Digest, :base64, digest)
    def to_s = hexdigest
    def digest_length = __native__(:Digest, :length, @name)
    def block_length = __native__(:Digest, :block_length, @name)

    class MD5 < Digest
      def self.algo = "md5"
    end

    class SHA1 < Digest
      def self.algo = "sha1"
    end

    class SHA256 < Digest
      def self.algo = "sha256"
    end

    class SHA384 < Digest
      def self.algo = "sha384"
    end

    class SHA512 < Digest
      def self.algo = "sha512"
    end
  end

  module HMAC
    def self.digest(digest, key, data) = __native__(:Digest, :hmac, __algo(digest), key.to_s, data.to_s)
    def self.hexdigest(digest, key, data) = __native__(:Digest, :hex, digest(digest, key, data))
    def self.base64digest(digest, key, data) = __native__(:Digest, :base64, digest(digest, key, data))
    def self.__algo(d) = d.is_a?(String) ? d : d.name
  end

  module PKCS5
    def self.pbkdf2_hmac(pass, salt, iter, len, digest) = __native__(:Digest, :pbkdf2, OpenSSL::HMAC.__algo(digest), pass.to_s, salt.to_s, iter, len)
    def self.pbkdf2_hmac_sha1(pass, salt, iter, len) = pbkdf2_hmac(pass, salt, iter, len, "sha1")
  end

  # (only its error class for now: ActiveRecord::Encryption names it at load)
  class Cipher
    class CipherError < OpenSSLError; end

    def self.ciphers = []
    def initialize(name)
      raise NotImplementedError, "OpenSSL::Cipher (#{name}) isn't supported yet"
    end
  end

  module KDF
    def self.pbkdf2_hmac(pass, salt:, iterations:, length:, hash:) = OpenSSL::PKCS5.pbkdf2_hmac(pass, salt, iterations, length, hash)
  end
end
