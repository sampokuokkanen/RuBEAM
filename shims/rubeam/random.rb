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

  def self.bytes(n) = SecureRandom.random_bytes(__size(n))

  def self.__size(n)
    unless n.is_a?(Integer)
      raise TypeError, "no implicit conversion #{n.nil? ? "from nil to integer" : "of #{n.class} into Integer"}" unless n.is_a?(Float) || n.respond_to?(:to_int)
      n = n.is_a?(Float) ? n.to_i : n.to_int
    end
    raise ArgumentError, "negative string size (or size too big)" if n < 0
    n
  end

  def self.urandom(n) = SecureRandom.random_bytes(n)
  def self.new_seed = SecureRandom.random_number(1 << 63)
  def self.hex(n = nil) = SecureRandom.hex(n)
  def self.uuid = SecureRandom.uuid
  def self.uuid_v4 = SecureRandom.uuid
  def self.base64(n = nil) = SecureRandom.base64(n)
  def self.urlsafe_base64(n = nil, padding = false) = SecureRandom.urlsafe_base64(n, padding)
  def self.alphanumeric(n = nil, chars: SecureRandom::ALPHANUMERIC) = SecureRandom.alphanumeric(n, chars: chars)

  # (the names are ones that a subclass doesn't have for its own)
  def seed = @__seed || Random.new_seed

  # (a subclass's initialize may not call this one: it has a seed all the same)
  def self.new(...) = super.__seeded

  def initialize(seed = Random.new_seed)
    raise TypeError, "no implicit conversion of nil into Integer" if seed.nil?
    raise TypeError, "no implicit conversion of #{seed.class} into Integer" unless seed.respond_to?(:to_int)
    n = seed.to_int
    raise TypeError, "can't convert #{seed.class} into Integer (#{seed.class}#to_int gives #{n.class})" unless n.is_a?(Integer)
    @__seed = n
    @__state = __native__(:Mt, :new, n)
  end

  def __seeded
    if @__state.nil?
      @__seed = Random.new_seed
      @__state = __native__(:Mt, :new, @__seed)
    end
    self
  end

  def initialize_copy(other) = @__state = (__native__(:Mt, :copy, @__state) unless @__state.nil?)
  # (one that's only allocated has no seed)
  def rand(n = (none = true)) = @__state.nil? ? (none ? Random.rand : Random.rand(n)) : none ? __native__(:Mt, :real, @__state) : __native__(:Mt, :rand, @__state, n, true)
  def random_number(n = 0) = @__state.nil? ? Random.random_number(n) : __native__(:Mt, :rand, @__state, n, false)

  def bytes(n)
    n = Random.__size(n)
    @__state.nil? ? Random.bytes(n) : __native__(:Mt, :bytes, @__state, n).b
  end

  def ==(other) = other.is_a?(Random) && @__seed == other.seed && __native__(:Mt, :same, @__state, other.__state)
  def __state = @__state
  def inspect = "#<Random>"
end
