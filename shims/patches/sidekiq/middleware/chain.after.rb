# RuBEAM: a middleware changes the job in place and yields to the next one, which finds
# the change. A Hash is a value here, so what they're given is a Job: used as the Hash it
# stands for, and one and the same for them all (but `is_a?(Hash)` is false). It's theirs
# until the chain is done: one that keeps the job keeps `job.to_h`.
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
    # (Enumerable's give an Array for these)
    def select(...) = @hash.select(...)
    def filter(...) = @hash.select(...)
    def reject(...) = @hash.reject(...)
    def compact = @hash.compact
    def transform_values(...) = @hash.transform_values(...)
    def transform_keys(...) = @hash.transform_keys(...)
    def key(value) = @hash.key(value)
    def value?(value) = @hash.value?(value)
    def has_value?(value) = @hash.value?(value)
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
    def ==(other) = @hash == (other.is_a?(Job) ? other.to_h : other)

    def delete(key)
      return (yield key if block_given?) unless @hash.key?(key)

      value = @hash[key]
      @hash = @hash.except(key)
      value
    end

    def replace(hash)
      @hash = hash.to_h
      self
    end
    def clear = replace({})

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

  # what runs inside the chain, by thread: the Hash the client has, and the job it became
  # (JobUtil#verify_json)
  RUNNING = :__sidekiq_job_in_chain

  def invoke(*args, &block)
    return yield if empty?

    __invoke(*args, &block)[0]
  end

  # [what the chain gave, the job as it left it]
  def __invoke(worker, hash, *rest)
    job = Job.new(hash)
    # (what the client's block gives is the job it had before)
    result = traverse(retrieve, 0, [worker, job, *rest]) do
      before = Thread.current[RUNNING]
      Thread.current[RUNNING] = [hash, job.to_h] if job.to_h["args"] != hash["args"]
      begin
        value = yield job.to_h
      ensure
        Thread.current[RUNNING] = before
      end
      value.is_a?(Hash) ? job : value
    end
    [result.is_a?(Job) ? result.to_h : result, job.to_h]
  ensure
    # (a thread that enqueues for ever would keep them all)
    __native__(:Holder, :release, job)
  end
end
