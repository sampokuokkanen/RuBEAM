require_relative "names"
puts "kind"
module Shelf
  module Kind
    @names = NAMES
    def self.names = @names
    def self.[](i) = @names[i]
  end
end
