# Rails finds an adapter by the name given to queue_adapter= (const_get), which
# loads its file. Files are loaded at compile time here: these two need no gem.
require "active_job/queue_adapters/inline_adapter"
require "active_job/queue_adapters/test_adapter"

# the test adapter collects what was enqueued: one object, whoever asks for it
require "corundum/holder"

module ActiveJob
  module QueueAdapters
    class TestAdapter
      include Corundum::Holder
    end
  end
end
