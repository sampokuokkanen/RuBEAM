# `require "securerandom"` for RuBEAM, on OTP's :crypto.
module Random::Formatter
end

module SecureRandom
  def self.random_bytes(n = nil) = __native__(:Web, :random_bytes, n || 16)
  def self.bytes(n) = random_bytes(n)
  def self.gen_random(n) = random_bytes(n)
  def self.hex(n = nil) = __native__(:Web, :hex_encode, random_bytes(n || 16))
  def self.base64(n = nil) = __native__(:Web, :base64, random_bytes(n || 16))

  def self.urlsafe_base64(n = nil, padding = false)
    __native__(:Digest, :url_base64, random_bytes(n || 16), padding ? true : false)
  end

  def self.uuid = __native__(:Web, :uuid)

  def self.uuid_v4 = uuid

  def self.random_number(n = 0)
    if n.is_a?(Float) || n == 0
      bits = __native__(:Web, :bytes_to_int, random_bytes(7)) >> 3
      f = bits.to_f / (1 << 53)
      n == 0 ? f : f * n
    elsif n.is_a?(Range)
      n.first + random_number(n.size)
    else
      __native__(:Web, :bytes_to_int, random_bytes(8)) % n
    end
  end

  def self.rand(n = 0) = random_number(n)

  ALPHANUMERIC = [*"A".."Z", *"a".."z", *"0".."9"].freeze

  def self.alphanumeric(n = nil, chars: ALPHANUMERIC)
    Array.new(n || 16) { chars[random_number(chars.size)] }.join
  end
end
