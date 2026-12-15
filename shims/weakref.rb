# `require "weakref"` for Corundum: values have no identity to collect, so a
# WeakRef is a plain delegator that is always alive.
require "delegate"

class WeakRef < Delegator
  class RefError < StandardError; end

  def __getobj__ = @__ref
  def __setobj__(obj)
    @__ref = obj
  end

  def weakref_alive? = true
end
