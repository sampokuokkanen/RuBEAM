# frozen_string_literal: true

# Corundum: ActiveSupport::WeakKeyMap as a plain Hash. Values have no identity
# to hold weakly.
module ActiveSupport
  class WeakKeyMap # :nodoc:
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

    def fetch_or_store(key)
      value = self[key]
      return value unless value.nil?
      value = yield
      self[key] ||= value
    end
  end
end
