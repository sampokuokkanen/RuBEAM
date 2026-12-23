# A lock between processes (Corundum.Native.Lock), for patches of code that
# defines methods or fills class-level state on first use: Monitor and Mutex
# just run their block. Locks of one name are one lock; it's reentrant.
module Corundum
  class GlobalLock
    def initialize(name)
      @name = name
    end

    def synchronize
      __native__(:Lock, :acquire, @name)
      begin
        yield
      ensure
        __native__(:Lock, :release, @name)
      end
    end
  end
end
