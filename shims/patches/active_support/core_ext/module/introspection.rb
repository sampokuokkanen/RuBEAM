# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/module/introspection.rb (MIT),
# without the per-class @parent_name cache (classes carry no state) and the
# `$`` match global (no globals): the parent name is everything before the
# last "::".

require "active_support/inflector"

class Module
  # Returns the name of the module containing this one.
  #
  #   M::N.module_parent_name # => "M"
  def module_parent_name
    name = self.name
    return if name.nil?

    i = name.rindex("::")
    i ? name[0, i] : nil
  end

  # Returns the module which contains this one according to its name.
  def module_parent
    module_parent_name ? ActiveSupport::Inflector.constantize(module_parent_name) : Object
  end

  # Returns all the parents of this module according to its name, ordered from
  # nested outwards. The receiver is not contained within the result.
  def module_parents
    parents = []
    if module_parent_name
      parts = module_parent_name.split("::")
      until parts.empty?
        parents << ActiveSupport::Inflector.constantize(parts * "::")
        parts.pop
      end
    end
    parents << Object unless parents.include? Object
    parents
  end
end
