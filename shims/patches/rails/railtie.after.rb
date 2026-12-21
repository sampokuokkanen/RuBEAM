# Corundum: Rails compares railties by identity (`r == self` in
# Application#railties_initializers, `include?(self)` and `railties - order` in
# #ordered_railties). Here an object is a value: the app in ordered_railties is
# a copy from before later changes and no longer equals the app, so the app
# took itself for another railtie and recursed into its own initializers
# without end. A railtie is the one instance of its class (Railtie.instance),
# so its class says which it is.
module Rails
  class Railtie
    def ==(other) = other.class == self.class
    def eql?(other) = other.class == self.class
    def hash = self.class.hash
  end
end
