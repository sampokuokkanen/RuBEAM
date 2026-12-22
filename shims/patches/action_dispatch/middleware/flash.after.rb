
# Corundum: the request's flash is one object for the controller, its views and
# the middleware; as a value, `flash[:notice] = x` changed the controller's copy.
require "corundum/holder"

module ActionDispatch
  class Flash
    class FlashHash
      include Corundum::Holder

      # Made at each call: kept, a copy of the flash (commit_flash's) would
      # still have the original's.
      def now = FlashNow.new(self)

      # `flash.now[:notice] = x` stores the FlashNow back where it came from;
      # what it changed is the flash itself
      def now=(_) = nil
    end
  end
end
