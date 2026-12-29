# RuBEAM: a middleware changes the job in place and yields to the next one, which finds
# the change. A Hash is a value here, so what they're given is a Job: used as the Hash it
# stands for, and one and the same for them all (but `is_a?(Hash)` is false).
#
# The chain itself is shared, as the configuration is: `client_middleware { |chain|
# chain.add … }` changes the configuration's own.
require "rubeam/holder"
require "rubeam/shared"

class Sidekiq::Middleware::Chain
  include RuBEAM::Shared

  class Job
    include RuBEAM::Holder
    include Enumerable

    def initialize(hash) = @hash = hash
    def [](key) = @hash[key]
    def []=(key, value)
      @hash[key] = value
    end
    def store(key, value)
      @hash[key] = value
    end
    def fetch(...) = @hash.fetch(...)
    def dig(...) = @hash.dig(...)
    def values_at(...) = @hash.values_at(...)
    def slice(...) = @hash.slice(...)
    def except(...) = @hash.except(...)
    def merge(...) = @hash.merge(...)
    def key?(key) = @hash.key?(key)
    def has_key?(key) = @hash.key?(key)
    def include?(key) = @hash.key?(key)
    def member?(key) = @hash.key?(key)
    def keys = @hash.keys
    def values = @hash.values
    def size = @hash.size
    def length = @hash.size
    def empty? = @hash.empty?
    def to_h = @hash
    def to_hash = @hash
    def to_json(...) = @hash.to_json(...)
    def to_s = @hash.to_s
    def inspect = @hash.inspect
    def ==(other) = @hash == other.to_h

    def delete(key)
      value = @hash[key]
      @hash = @hash.except(key)
      value
    end

    def merge!(...)
      @hash = @hash.merge(...)
      self
    end
    alias update merge!

    def each(&block)
      return @hash.each unless block

      @hash.each(&block)
      self
    end
    alias each_pair each
  end

  def invoke(*args, &block)
    return yield if empty?

    job = Job.new(args[1])
    args[1] = job
    # (what the client's block gives is the job it had before)
    result = traverse(retrieve, 0, args) do
      value = yield
      value.is_a?(Hash) ? job : value
    end
    result.is_a?(Job) ? result.to_h : result
  end
end
