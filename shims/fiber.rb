# Fiber storage (`Fiber[:k]`, `Fiber.current.storage`): per process, like
# thread locals (see thread.rb); a request runs in its own process.
require "thread"

class Fiber
  def self.[](k) = Thread.__tl_get([:fiber, k])
  def self.[]=(k, v)
    Thread.__tl_set([:fiber, k], v)
  end

  def self.current = new
  def storage = {}
  def alive? = true
end
