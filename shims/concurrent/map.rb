# concurrent-ruby's Concurrent::Map, for Corundum: an identity (see
# Corundum::Native::SharedMap), so what's put in it through one reference is
# there through every other, and in every process once it's reachable from a
# constant or a class.
module Concurrent
  class Map
    include Enumerable

    def initialize(options = nil, &default)
      @map = __native__(:SharedMap, :new)
      @default = default
    end

    def [](key)
      v = __native__(:SharedMap, :get, @map, key)
      return v unless v == :__missing__

      @default ? @default.call(self, key) : nil
    end

    def []=(key, value)
      __native__(:SharedMap, :put, @map, key, value)
    end

    def put(key, value) = __native__(:SharedMap, :put, @map, key, value)
    def get(key) = self[key]
    def key?(key) = __native__(:SharedMap, :get, @map, key) != :__missing__
    def value?(value) = values.include?(value)
    def keys = __native__(:SharedMap, :keys, @map)
    def to_h = __native__(:SharedMap, :to_h, @map)
    def values = to_h.values
    def size = __native__(:SharedMap, :size, @map)
    def empty? = size == 0

    def fetch(key, default = nil)
      v = __native__(:SharedMap, :get, @map, key)
      return v unless v == :__missing__
      return yield(key) if block_given?
      return default unless default.nil?

      raise KeyError, "key not found: #{key.inspect}"
    end

    def fetch_or_store(key, default = nil)
      v = __native__(:SharedMap, :get, @map, key)
      return v unless v == :__missing__

      __native__(:SharedMap, :put_new, @map, key, block_given? ? yield(key) : default)
    end

    def compute_if_absent(key)
      v = __native__(:SharedMap, :get, @map, key)
      return v unless v == :__missing__

      __native__(:SharedMap, :put_new, @map, key, yield)
    end

    def compute_if_present(key)
      v = __native__(:SharedMap, :get, @map, key)
      return nil if v == :__missing__

      __keep(key, yield(v))
    end

    def compute(key)
      v = __native__(:SharedMap, :get, @map, key)
      __keep(key, yield(v == :__missing__ ? nil : v))
    end

    def merge_pair(key, value)
      v = __native__(:SharedMap, :get, @map, key)
      __keep(key, v == :__missing__ ? value : yield(v))
    end

    def put_if_absent(key, value)
      v = __native__(:SharedMap, :get, @map, key)
      return v unless v == :__missing__

      __native__(:SharedMap, :put, @map, key, value)
      nil
    end

    def get_and_set(key, value)
      v = __native__(:SharedMap, :get, @map, key)
      __native__(:SharedMap, :put, @map, key, value)
      v == :__missing__ ? nil : v
    end

    def replace_if_exists(key, value)
      v = __native__(:SharedMap, :get, @map, key)
      return nil if v == :__missing__

      __native__(:SharedMap, :put, @map, key, value)
      v
    end

    def delete(key) = __native__(:SharedMap, :delete, @map, key)

    def clear
      __native__(:SharedMap, :clear, @map)
      self
    end

    def each_pair(&block)
      to_h.each_pair(&block)
      self
    end

    def each(&block) = each_pair(&block)
    def each_key(&block) = keys.each(&block)
    def each_value(&block) = values.each(&block)
    def key(value) = to_h.key(value)

    def dup
      m = Concurrent::Map.new(&@default)
      to_h.each_pair { |k, v| m.put(k, v) }
      m
    end

    def clone(freeze: nil) = dup

    def inspect = "#<Concurrent::Map entries=#{size} default_proc=#{@default.inspect}>"

    private
      def __keep(key, v)
        if v.nil?
          __native__(:SharedMap, :delete, @map, key)
          nil
        else
          __native__(:SharedMap, :put, @map, key, v)
        end
      end
  end
end
