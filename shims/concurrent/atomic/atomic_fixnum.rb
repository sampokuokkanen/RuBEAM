# Concurrent::AtomicFixnum for Corundum: a counter in a cell, so every copy of
# its owner (a connection pool's query cache version) sees the same count.
module Concurrent
  class AtomicFixnum
    def initialize(initial = 0)
      @cell = __native__(:Cell, :new, initial)
    end

    def value = __native__(:Cell, :get, @cell)

    def value=(v)
      __native__(:Cell, :set, @cell, v)
    end

    def increment(delta = 1) = __native__(:Cell, :add, @cell, delta)
    alias_method :up, :increment

    def decrement(delta = 1) = __native__(:Cell, :add, @cell, -delta)
    alias_method :down, :decrement

    def compare_and_set(expect, update)
      return false unless value == expect
      self.value = update
      true
    end

    def update
      self.value = yield(value)
    end

    def to_s = value.to_s
    alias_method :inspect, :to_s
  end
end
