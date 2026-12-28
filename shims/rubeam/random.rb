# Random for RuBEAM, on SecureRandom's numbers. A generator with a seed gives the
# same numbers each time, which are Ruby's own only if its algorithm is: it raises.
require "securerandom"

class Random
  def self.rand(n = 0) = SecureRandom.random_number(n)
  def self.random_number(n = 0) = SecureRandom.random_number(n)
  def self.bytes(n) = SecureRandom.random_bytes(n)
  def self.urandom(n) = SecureRandom.random_bytes(n)
  def self.new_seed = SecureRandom.random_number(1 << 63)
  def self.hex(n = nil) = SecureRandom.hex(n)
  def self.uuid = SecureRandom.uuid
  def self.uuid_v4 = SecureRandom.uuid
  def self.base64(n = nil) = SecureRandom.base64(n)
  def self.urlsafe_base64(n = nil, padding = false) = SecureRandom.urlsafe_base64(n, padding)
  def self.alphanumeric(n = nil, chars: SecureRandom::ALPHANUMERIC) = SecureRandom.alphanumeric(n, chars: chars)

  def initialize(seed = nil)
    raise NotImplementedError, "Random.new with a seed isn't supported by RuBEAM: the numbers wouldn't be Ruby's. Use Random.new, or keep the numbers you need" if seed
  end

  def rand(n = 0) = SecureRandom.random_number(n)
  def random_number(n = 0) = SecureRandom.random_number(n)
  def bytes(n) = SecureRandom.random_bytes(n)
end
