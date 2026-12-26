# `require "openssl"` for RuBEAM: digests, HMAC and PBKDF2 on OTP's :crypto.
# (Keys and certificates aren't supported yet: PKey's classes raise.)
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

  module Random
    def self.random_bytes(n) = __native__(:Web, :random_bytes, n)
    def self.bytes(n) = random_bytes(n)
  end

  # What libraries name when they rescue and configure; there are no TLS sockets yet
  module SSL
    VERIFY_NONE = 0
    VERIFY_PEER = 1

    class SSLError < OpenSSLError; end
  end

  class Digest
    def self.algo = @algo || raise(OpenSSLError, "abstract digest")
    def self.digest(name_or_data, data = nil) = data.nil? ? __native__(:Digest, :digest, algo, name_or_data.to_s) : __native__(:Digest, :digest, name_or_data, data.to_s)
    def self.hexdigest(name_or_data, data = nil) = data.nil? ? __native__(:Digest, :hexdigest, algo, name_or_data.to_s) : __native__(:Digest, :hexdigest, name_or_data, data.to_s)
    def self.base64digest(name_or_data, data = nil) = __native__(:Digest, :base64, digest(name_or_data, data))
    def self.file(file) = new.update(File.binread(file.respond_to?(:path) ? file.path : file))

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

  class HMAC
    def initialize(key, digest)
      @key = key.to_s
      @algo = OpenSSL::HMAC.__algo(digest)
      @buf = ""
    end

    def update(data)
      @buf += data
      self
    end

    def <<(data) = update(data)

    def reset
      @buf = ""
      self
    end

    def digest = __native__(:Digest, :hmac, @algo, @key, @buf)
    def hexdigest = __native__(:Digest, :hex, digest)
    def base64digest = __native__(:Digest, :base64, digest)
    def to_s = hexdigest

    def self.digest(digest, key, data) = __native__(:Digest, :hmac, __algo(digest), key.to_s, data.to_s)
    def self.hexdigest(digest, key, data) = __native__(:Digest, :hex, digest(digest, key, data))
    def self.base64digest(digest, key, data) = __native__(:Digest, :base64, digest(digest, key, data))
    def self.__algo(d) = d.is_a?(String) ? d : d.name
  end

  module PKCS5
    def self.pbkdf2_hmac(pass, salt, iter, len, digest) = __native__(:Digest, :pbkdf2, OpenSSL::HMAC.__algo(digest), pass.to_s, salt.to_s, iter, len)
    def self.pbkdf2_hmac_sha1(pass, salt, iter, len) = pbkdf2_hmac(pass, salt, iter, len, "sha1")
  end

  # AES in GCM and CBC mode. The data is collected and `final` returns all of
  # it, where OpenSSL's `update` returns what it has so far: `update(x) << final`
  # is the same, and nothing decrypted is handed out before its tag is checked.
  class Cipher
    class CipherError < OpenSSLError; end
    class AuthTagError < CipherError; end

    NAMES = %w[aes-128-cbc aes-128-gcm aes-192-cbc aes-192-gcm aes-256-cbc aes-256-gcm].freeze

    def self.ciphers = NAMES

    attr_reader :key_len

    def initialize(name)
      @cipher = name.to_s.downcase
      unless NAMES.include?(@cipher)
        raise NotImplementedError, "OpenSSL::Cipher: #{name} isn't supported, only #{NAMES.join(", ")}"
      end

      @key_len = @cipher[4, 3].to_i / 8
      @data = ""
      @auth_data = ""
    end

    def name = @cipher.upcase
    def authenticated? = @cipher.end_with?("gcm")
    def iv_len = authenticated? ? 12 : 16
    def block_size = authenticated? ? 1 : 16

    def encrypt
      @mode = :encrypt
      self
    end

    def decrypt
      @mode = :decrypt
      self
    end

    def key=(key)
      raise ArgumentError, "key must be #{key_len} bytes" if key.bytesize != key_len
      @key = key
    end

    def iv=(iv)
      raise ArgumentError, "iv must be #{iv_len} bytes" if iv.bytesize != iv_len
      @iv = iv
    end

    def random_key = self.key = __native__(:Web, :random_bytes, key_len)
    def random_iv = self.iv = __native__(:Web, :random_bytes, iv_len)

    def auth_data=(data)
      raise CipherError, "AEAD not supported by this cipher" unless authenticated?
      @auth_data = data
    end

    # (a shorter tag is easier to forge: OpenSSL takes one, this doesn't)
    def auth_tag=(tag)
      raise CipherError, "authentication tag not supported by this cipher" unless authenticated?
      raise ArgumentError, "auth_tag must be 16 bytes" if tag.bytesize != 16
      @auth_tag = tag
    end

    def auth_tag(length = 16)
      raise CipherError, "retrieving the authentication tag failed" if @mode != :encrypt || @auth_tag.nil?
      @auth_tag[0, length]
    end

    def update(data)
      raise CipherError, "call encrypt or decrypt first" unless @mode
      @data += data
      ""
    end

    def final
      raise CipherError, "call encrypt or decrypt first" unless @mode
      raise CipherError, "no key set" unless @key
      raise CipherError, "no iv set" unless @iv

      data = @data
      @data = ""
      if @mode == :encrypt
        out, @auth_tag = __native__(:Digest, :encrypt, @cipher, @key, @iv, data, @auth_data)
        out
      else
        raise AuthTagError, "no auth_tag set" if authenticated? && @auth_tag.nil?
        __native__(:Digest, :decrypt, @cipher, @key, @iv, data, @auth_data, @auth_tag) ||
          raise(authenticated? ? AuthTagError.new("AEAD authentication tag verification failed") : CipherError.new("bad decrypt"))
      end
    end
  end

  module KDF
    def self.pbkdf2_hmac(pass, salt:, iterations:, length:, hash:) = OpenSSL::PKCS5.pbkdf2_hmac(pass, salt, iterations, length, hash)
  end

  # The classes, which libraries name as they load (jwt's lists of key types).
  # Keys themselves aren't supported yet.
  module PKey
    UNSUPPORTED__ = "OpenSSL keys (EC, RSA) aren't supported under RuBEAM yet"

    class PKeyError < OpenSSLError; end
    class ECError < PKeyError; end
    class RSAError < PKeyError; end

    def self.read(*) = raise(NotImplementedError, UNSUPPORTED__)

    class PKey
      def self.generate(*) = raise(NotImplementedError, UNSUPPORTED__)
      def initialize(*) = raise(NotImplementedError, UNSUPPORTED__)
    end

    class RSA < PKey; end

    class EC < PKey
      class Group
        def initialize(*) = raise(NotImplementedError, UNSUPPORTED__)
      end

      class Point
        def initialize(*) = raise(NotImplementedError, UNSUPPORTED__)
      end
    end
  end
end
