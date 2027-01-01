# InheritableOptions with a default of their own, and with their parent's settings
require "active_support"
require "active_support/ordered_options"
options = ActiveSupport::InheritableOptions.new
options.default = :fallback
p options[:missing], options.missing
options[:here] = nil
p options[:here]
parent = ActiveSupport::OrderedOptions.new
parent[:a] = 1
child = ActiveSupport::InheritableOptions.new(parent)
p child[:a], child.inheritable_copy[:a], child.inheritable_copy[:b]
child[:a] = nil
p child[:a], child.inheritable_copy[:a]
child.default = 5
p child[:a], child[:b], child.inheritable_copy[:b]
child.default_proc = ->(_, key) { "no #{key}" }
p child[:b], child.inheritable_copy[:b]
p ActiveSupport::InheritableOptions.new({ x: 1 })[:x]
