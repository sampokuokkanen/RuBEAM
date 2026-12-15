# `require "delegate"` for Corundum: Delegator / SimpleDelegator forward what
# they don't define to the wrapped object via method_missing.
class Delegator
  def initialize(obj)
    __setobj__(obj)
  end

  def method_missing(m, *args, &block)
    target = __getobj__
    if target.respond_to?(m)
      target.__send__(m, *args, &block)
    else
      super
    end
  end

  def respond_to_missing?(m, include_private = false) = __getobj__.respond_to?(m, include_private)

  def ==(other) = other.equal?(self) || __getobj__ == other
  def !=(other) = !(self == other)
  def eql?(other) = other.equal?(self) || __getobj__.eql?(other)
  def hash = __getobj__.hash
  def to_s = __getobj__.to_s
  def inspect = __getobj__.inspect
  def !() = !__getobj__
end

class SimpleDelegator < Delegator
  def __getobj__ = @delegate_sd_obj

  def __setobj__(obj)
    @delegate_sd_obj = obj
  end
end

# DelegateClass(Klass): a SimpleDelegator superclass
def DelegateClass(_klass) = SimpleDelegator
