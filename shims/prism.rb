# `require "prism"` for Corundum: Ruby's parser. Rails uses it to point at the
# failing part of a template's line; a compiled program has no source to parse.
module Prism
  def self.parse(source, **) = raise(NotImplementedError, "Prism isn't available in a compiled program")
end
