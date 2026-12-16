# Concurrent::ReadWriteLock for Corundum: a Ruby program's state isn't shared
# between BEAM processes, so there is nothing for the lock to protect.
module Concurrent
  class ReadWriteLock
    def with_read_lock = yield
    def with_write_lock = yield
    def acquire_read_lock = true
    def release_read_lock = true
    def acquire_write_lock = true
    def release_write_lock = true
    def write_locked? = false
    def has_waiters? = false
  end
end
