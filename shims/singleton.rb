# `require "singleton"` for Corundum. Objects are values, so `instance` can
# return a fresh one: every instance of a class with no state is equal.
module Singleton
  def self.included(base)
    base.extend(SingletonClassMethods)
  end

  def dup = self
  def clone = self

  module SingletonClassMethods
    def instance = new
  end
end
