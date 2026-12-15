# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's descendants_tracker.rb (MIT). The class
# hierarchy is closed and known at compile time, and nothing is reloaded, so
# this is Class#subclasses / #descendants (computed from the program).
module ActiveSupport
  module DescendantsTracker
    def self.disable_clear! = nil
    def self.clear(_classes) = nil
    def self.reject!(classes) = classes
    def self.subclasses(klass) = klass.subclasses
    def self.descendants(klass) = klass.descendants

    def descendants = subclasses.flat_map { |k| [k] + k.descendants }
  end
end
