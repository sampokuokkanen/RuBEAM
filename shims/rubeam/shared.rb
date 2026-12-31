# A class that includes this has objects every thread and request shares, wherever
# they're kept (an object with a lock in a constant is one without: see
# RuBEAM::Compiler::SharedObjects). Its Mutex or Monitor locks. What it holds is a
# value: reading an instance variable copies it, so many entries go in a SharedHash.
#
# Nothing frees such an object's state, as no process owns it: for what lives as
# long as the program, like a cache store.
require "rubeam/holder"

module RuBEAM
  module Shared
  end

  # A Hash all processes read and write, a row of a table for each key: reading one
  # copies its value only (and no string over 64 bytes). Each call is done at once;
  # several together need a lock.
  class SharedHash
    def initialize = @id = __native__(:SharedTable, :new)
    def [](key) = __native__(:SharedTable, :get, @id, key)
    def []=(key, value)
      __native__(:SharedTable, :put, @id, key, value)
    end
    def key?(key) = __native__(:SharedTable, :key?, @id, key)
    def delete(key) = __native__(:SharedTable, :delete, @id, key)
    def keys = __native__(:SharedTable, :keys, @id)
    def values = keys.map { |k| self[k] }
    def size = __native__(:SharedTable, :size, @id)
    def length = size
    def empty? = size == 0
    def any? = size > 0
    def to_h = keys.to_h { |k| [k, self[k]] }

    def clear
      __native__(:SharedTable, :clear, @id)
      self
    end

    def each
      keys.each { |k| yield k, self[k] }
      self
    end

    def inspect = to_h.inspect
  end
end
