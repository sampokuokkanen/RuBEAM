# ObjectSpace's weak maps for Corundum: plain maps. Values have no identity to
# hold weakly, and nothing is collected out from under a key.
module ObjectSpace
  class WeakMap
    include Enumerable

    def initialize
      @map = {}
    end

    def [](key) = @map[key]

    def []=(key, value)
      @map[key] = value
    end

    def key?(key) = @map.key?(key)
    alias_method :include?, :key?
    alias_method :member?, :key?

    def delete(key) = @map.delete(key)
    def keys = @map.keys
    def values = @map.values
    def size = @map.size
    alias_method :length, :size

    def each(&block)
      @map.each(&block)
      self
    end
    alias_method :each_pair, :each

    def each_key(&block)
      @map.each_key(&block)
      self
    end

    def each_value(&block)
      @map.each_value(&block)
      self
    end
  end

  class WeakKeyMap
    def initialize
      @map = {}
    end

    def [](key) = @map[key]

    def []=(key, value)
      @map[key] = value
    end

    def key?(key) = @map.key?(key)
    def getkey(key) = @map.key?(key) ? key : nil
    def delete(key) = @map.delete(key)

    def clear
      @map.clear
      self
    end
  end
end
