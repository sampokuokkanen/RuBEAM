# Random for RuBEAM, on SecureRandom's numbers. A generator with a seed gives Ruby's
# own numbers for it (RuBEAM.Native.Mt).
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

  attr_reader :seed

  def initialize(seed = nil)
    @seed = seed && Integer(seed)
    @state = @seed && __native__(:Mt, :new, @seed)
  end

  def initialize_copy(other) = @state &&= __native__(:Mt, :copy, @state)

  def rand(n = (none = true))
    return none ? SecureRandom.random_number : SecureRandom.random_number(n) unless @state
    none ? __native__(:Mt, :real, @state) : __native__(:Mt, :rand, @state, n, true)
  end

  def random_number(n = 0) = @state ? __native__(:Mt, :rand, @state, n, false) : SecureRandom.random_number(n)
  def bytes(n) = @state ? __native__(:Mt, :bytes, @state, n).b : SecureRandom.random_bytes(n)
  def ==(other) = other.is_a?(Random) && (@state ? @seed == other.seed && __native__(:Mt, :same, @state, other.__state) : equal?(other))
  def __state = @state
  def inspect = "#<Random>"
end
