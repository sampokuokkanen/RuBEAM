# RuBEAM: a railtie (an engine, the application) is one object that Rails
# holds in many places: in Railtie.instance, in each initializer's context, in
# the application's list of railties. Initializers run on their context
# (`instance_exec`) and set its state (`@app`, the middleware stack, routes),
# which must show in Railtie.instance. So railties are holders (see
# RuBEAM::Holder): every copy shares one state, and the application is
# published once it is initialized, for request processes to read.
require "rubeam/holder"

module Rails
  class Railtie
    include RuBEAM::Holder

    # Rails compares railties by identity (`r == self` in
    # Application#railties_initializers, `include?(self)` in #ordered_railties).
    # A railtie is the one instance of its class, so its class says which it is.
    def ==(other) = other.class == self.class
    def eql?(other) = other.class == self.class
    def hash = self.class.hash

    # (`config.active_storage.previewers = […]` in an engine's body: the config it
    # changed is stored again. Rails has this writer in Application only)
    attr_writer :config
  end
end
