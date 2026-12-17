
# Corundum: a controller is one object for its callbacks, its instrumentation
# blocks and its views (see Corundum::Holder), as in Ruby.
require "corundum/holder"

module ActionController
  class Metal
    include Corundum::Holder
  end
end
