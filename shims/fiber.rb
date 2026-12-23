# Fiber storage (`Fiber[:k]`, `Fiber.current.storage`): per process, like
# thread locals (see thread.rb); a request runs in its own process.
require "thread"

class Fiber
  def self.[](k) = Thread.__tl_get([:fiber, k])
  def self.[]=(k, v)
    Thread.__tl_set([:fiber, k], v)
  end

  # (one fiber a process, and its object has no state: any two are equal, so
  # one made once is the same key in `level_override[Fiber.current]`, without
  # a `new` each call, 13 a request: 320 -> ~20 ns)
  CURRENT = new
  def self.current = CURRENT
  def storage = {}
  def alive? = true
end
