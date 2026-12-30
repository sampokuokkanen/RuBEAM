# RuBEAM: the gem locks the stack by freezing its Array of handlers, and asks `frozen?`.
# An Array is a value here, frozen from the start, so the lock is a variable. (A request locks
# its own copy: a connection is a value, so that one kept on a class serves every request.)
module Faraday
  class RackBuilder
    def initialize_dup(original)
      super
      @adapter = original.adapter
      @handlers = original.handlers.dup
      @app = nil
      @locked = false
    end

    def lock!
      @locked = true
      @handlers
    end

    def locked? = @locked ? true : false
  end
end
