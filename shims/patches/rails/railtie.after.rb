# Corundum: a railtie (an engine, the application) is one object that Rails
# holds in many places: in Railtie.instance, in each initializer's context, in
# the application's list of railties. Initializers run on their context
# (`instance_exec`) and set its state (`@app`, the middleware stack, routes),
# which must show in Railtie.instance. So railties are holders (see
# Corundum::Holder): every copy shares one state, and the application is
# published once it is initialized, for request processes to read.
require "corundum/holder"

module Rails
  class Railtie
    include Corundum::Holder

    # Rails compares railties by identity (`r == self` in
    # Application#railties_initializers, `include?(self)` in #ordered_railties).
    # A railtie is the one instance of its class, so its class says which it is.
    def ==(other) = other.class == self.class
    def eql?(other) = other.class == self.class
    def hash = self.class.hash
  end
end
