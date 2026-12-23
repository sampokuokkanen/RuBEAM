# Corundum: shared, changing state behind a handle (see Corundum::Holder), as
# for controllers. The callbacks, the rescue_from and discard_on handlers and
# the queue adapter all hold the job that's being performed, and change it
# (executions, successfully_enqueued, what the job itself sets).
require "corundum/holder"

module ActiveJob
  class Base
    include Corundum::Holder
  end
end
