# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/object/duplicable.rb (MIT), minus
# the runtime probe `Object.instance_method(:duplicable?).dup` and the Method /
# UnboundMethod definitions it guards (false on Ruby >= 3.4, so never made).

class Object
  # Can you safely dup this object?
  #
  # False for method objects;
  # true otherwise.
  def duplicable?
    true
  end
end

require "singleton"

module Singleton
  # Singleton instances are not duplicable:
  #
  #   Class.new.include(Singleton).instance.dup # TypeError (can't dup instance of singleton
  def duplicable?
    false
  end
end
