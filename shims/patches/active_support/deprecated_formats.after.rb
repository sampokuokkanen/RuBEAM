# Corundum: the deprecated mutable format hashes (Time::DATE_FORMATS & co.) are
# plain copies. CRuby gives each mutator a singleton method that republishes a
# Ractor-shareable snapshot; here the copy is read directly (lookup reads
# DEPRECATED_LIST on the main Ractor), so there's nothing to republish.
module ActiveSupport
  module DeprecatedFormats # :nodoc:
    def self.build(builtins)
      builtins.dup
    end
  end
end
