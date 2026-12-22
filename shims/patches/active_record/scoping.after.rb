
# Corundum: the scopes in force are one object per thread, changed by
# `scoping` and read by every query in its block; as a value, `scoping` changed
# a copy, and the block's queries weren't scoped.
require "corundum/holder"

module ActiveRecord
  module Scoping
    class ScopeRegistry
      include Corundum::Holder
    end
  end
end
