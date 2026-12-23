# Corundum has no Ractor, so Rails takes its branch that locks a Mutex on every
# read (LogSubscriber.event_method_for, 4 a subscriber check: 635 ns, CRuby 54).
# A class's state is read whole, as a value, so a read needs no lock: only
# filling a missing key takes it, as Rails' own branch for Ractor does.
module ActiveSupport
  module Ractors
    def self.[](key)
      @local_storage[key]
    end

    def self.store_if_absent(key, &block)
      @local_storage[key] || @local_storage_lock.synchronize { @local_storage[key] ||= block.call }
    end
  end
end
