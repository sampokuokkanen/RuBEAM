# Concurrent::ThreadLocalVar for Corundum: a per-process value (the BEAM
# process dictionary would be the real thing; values here are copies anyway).
module Concurrent
  class ThreadLocalVar
    attr_accessor :value

    def initialize(default = nil, &default_block)
      @value = default_block ? default_block.call : default
    end

    def bind(value)
      old = @value
      @value = value
      r = yield
      @value = old
      r
    end
  end
end
