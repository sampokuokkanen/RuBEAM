# `require "singleton"` for RuBEAM: the class keeps the one instance. What `Conf.instance.x = 1` changes goes back
# to the class; for one that's changed through another method's return value, include RuBEAM::Shared in the class.
# A holder's state is its process's own, so each process has an instance of its own.
module Singleton
  def self.included(base)
    base.extend(SingletonClassMethods)
    base.private_class_method :new, :allocate
  end

  def dup = raise(TypeError, "can't dup instance of singleton #{self.class}")
  def clone = raise(TypeError, "can't clone instance of singleton #{self.class}")

  module SingletonClassMethods
    def instance = @singleton__instance__ ||= new
  end
end
