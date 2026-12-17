# frozen_string_literal: true

require "concurrent/map"

# Corundum: ActiveSupport::WeakKeyMap over a Concurrent::Map: what's put in it
# through one reference is there for all. Values have no identity to hold
# weakly, so its keys stay.
module ActiveSupport
  class WeakKeyMap # :nodoc:
    def initialize
      @map = Concurrent::Map.new
    end

    def [](key) = @map[key]
    def []=(key, value)
      @map.put(key, value)
    end

    def key?(key) = @map.key?(key)
    def getkey(key) = @map.key?(key) ? key : nil
    def delete(key) = @map.delete(key)

    def clear
      @map.clear
      self
    end

    def fetch_or_store(key)
      value = @map[key]
      return value unless value.nil?

      @map.fetch_or_store(key) { yield }
    end
  end
end
