# Concurrent::AtomicBoolean for Corundum (a value: no sharing to protect).
module Concurrent
  class AtomicBoolean
    def initialize(initial = false)
      @value = !!initial
    end

    def value = @value
    def value=(v)
      @value = !!v
    end

    def true? = @value
    def false? = !@value

    def make_true
      was = @value
      @value = true
      !was
    end

    def make_false
      was = @value
      @value = false
      was
    end
  end
end
