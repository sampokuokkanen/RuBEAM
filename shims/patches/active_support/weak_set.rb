# frozen_string_literal: true

# Corundum: ActiveSupport::WeakSet as a plain set. Values have no identity to
# hold weakly; the members (connection pools) live as long as the program.
require "set"

module ActiveSupport
  class WeakSet # :nodoc:
    def initialize
      @set = Set.new
    end

    def [](object) = @set.include?(object)
    alias_method :include?, :[]

    def []=(object, present)
      present ? @set.add(object) : @set.delete(object)
    end

    def <<(object)
      @set.add(object)
      self
    end

    def to_a = @set.to_a

    def each(&block)
      @set.each(&block)
      self
    end
  end
end
