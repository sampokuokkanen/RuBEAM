# Fiber storage (`Fiber[:k]`): per process, like thread locals (see thread.rb);
# a request runs in its own process. A new thread starts with a copy of it.
require "thread"

class Fiber
  def self.[](k) = __native__(:Thread, :fiber_get, k)
  def self.[]=(k, v)
    __native__(:Thread, :fiber_put, k, v)
  end

  # (one fiber a process, and its object has no state: any two are equal, so
  # one made once is the same key in `level_override[Fiber.current]`, without
  # a `new` each call, 13 a request: 320 -> ~20 ns)
  CURRENT = new
  def self.current = CURRENT
  def storage = {}
  def alive? = true
end
