# Random for RuBEAM, on SecureRandom's numbers. A generator with a seed gives Ruby's
# own numbers for it (RuBEAM.Native.Mt).
require "securerandom"

class Random
  def self.rand(n = (none = true))
    return SecureRandom.random_number(0) if none
    raise ArgumentError, "invalid argument - #{n}" if n.nil? || (n.is_a?(Numeric) && n <= 0)
    SecureRandom.random_number(n)
  end

  def self.random_number(n = 0) = SecureRandom.random_number(n)

  def self.bytes(n)
    raise ArgumentError, "negative string size (or size too big)" if n.is_a?(Integer) && n < 0
    SecureRandom.random_bytes(n)
  end

  def self.urandom(n) = SecureRandom.random_bytes(n)
  def self.new_seed = SecureRandom.random_number(1 << 63)
  def self.hex(n = nil) = SecureRandom.hex(n)
  def self.uuid = SecureRandom.uuid
  def self.uuid_v4 = SecureRandom.uuid
  def self.base64(n = nil) = SecureRandom.base64(n)
  def self.urlsafe_base64(n = nil, padding = false) = SecureRandom.urlsafe_base64(n, padding)
  def self.alphanumeric(n = nil, chars: SecureRandom::ALPHANUMERIC) = SecureRandom.alphanumeric(n, chars: chars)

  attr_reader :seed

  # (a subclass's initialize may not call this one: it has a seed all the same)
  def self.new(...) = super.__seeded

  def initialize(seed = Random.new_seed)
    raise TypeError, "no implicit conversion of nil into Integer" if seed.nil?
    raise TypeError, "no implicit conversion of #{seed.class} into Integer" unless seed.respond_to?(:to_int)
    n = seed.to_int
    raise TypeError, "can't convert #{seed.class} into Integer (#{seed.class}#to_int gives #{n.class})" unless n.is_a?(Integer)
    @seed = n
    @state = __native__(:Mt, :new, n)
  end

  def __seeded
    if @state.nil?
      @seed = Random.new_seed
      @state = __native__(:Mt, :new, @seed)
    end
    self
  end

  def initialize_copy(other) = @state = __native__(:Mt, :copy, @state)
  def rand(n = (none = true)) = none ? __native__(:Mt, :real, @state) : __native__(:Mt, :rand, @state, n, true)
  def random_number(n = 0) = __native__(:Mt, :rand, @state, n, false)

  def bytes(n)
    raise ArgumentError, "negative string size (or size too big)" if n.is_a?(Integer) && n < 0
    __native__(:Mt, :bytes, @state, n).b
  end

  def ==(other) = other.is_a?(Random) && @seed == other.seed && __native__(:Mt, :same, @state, other.__state)
  def __state = @state
  def inspect = "#<Random>"
end
