# concurrent-ruby's Concurrent::Map, for Corundum. Values are immutable and
# processes share nothing, so a plain map is already thread-safe. A map passed
# around is a copy: one used as a cache (`Map.new { |h, k| h[k] = compute(k) }`)
# computes the value on a miss without keeping it in the caller's copy.
module Concurrent
  class Map
    include Enumerable

    def initialize(options = nil, &default)
      @h = {}
      @default = default
    end

    def [](key)
      if @h.key?(key)
        @h[key]
      elsif @default
        @default.call(self, key)
      end
    end

    def []=(key, value)
      @h[key] = value
    end

    def put(key, value) = (self[key] = value)
    def get(key) = self[key]
    def key?(key) = @h.key?(key)
    def value?(value) = @h.value?(value)
    def keys = @h.keys
    def values = @h.values
    def size = @h.size
    def empty? = @h.empty?

    def fetch(key, default = nil)
      return @h[key] if @h.key?(key)
      return yield(key) if block_given?
      return default unless default.nil?

      raise KeyError, "key not found: #{key.inspect}"
    end

    def fetch_or_store(key, default = nil)
      return @h[key] if @h.key?(key)

      @h[key] = block_given? ? yield(key) : default
    end

    def compute_if_absent(key)
      return @h[key] if @h.key?(key)

      @h[key] = yield
    end

    def compute_if_present(key)
      return nil unless @h.key?(key)

      v = yield(@h[key])
      v.nil? ? @h.delete(key) : (@h[key] = v)
    end

    def compute(key)
      v = yield(@h[key])
      v.nil? ? @h.delete(key) : (@h[key] = v)
    end

    def merge_pair(key, value)
      v = @h.key?(key) ? yield(@h[key]) : value
      v.nil? ? @h.delete(key) : (@h[key] = v)
    end

    def put_if_absent(key, value)
      return @h[key] if @h.key?(key)

      @h[key] = value
      nil
    end

    def get_and_set(key, value)
      old = @h[key]
      @h[key] = value
      old
    end

    def replace_if_exists(key, value)
      return nil unless @h.key?(key)

      old = @h[key]
      @h[key] = value
      old
    end

    def delete(key) = @h.delete(key)
    def clear = (@h = {}; self)

    def each_pair(&block)
      @h.each_pair(&block)
      self
    end

    def each(&block) = each_pair(&block)
    def each_key(&block) = @h.each_key(&block)
    def each_value(&block) = @h.each_value(&block)
    def key(value) = @h.key(value)
    def to_h = @h.dup
    def inspect = "#<Concurrent::Map entries=#{@h.size} default_proc=#{@default.inspect}>"
  end
end
