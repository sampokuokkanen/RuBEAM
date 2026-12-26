# RuBEAM: an action that includes Live runs on a thread that shares its response
# with the request's. A thread here has a copy: nothing it wrote would arrive.
module ActionController
  module Live
    def self.live_thread_pool_executor
      raise NotImplementedError, "ActionController::Live isn't supported by RuBEAM: a thread's writes to the response would be lost. Give the response an Enumerator (self.response_body = Enumerator.new { |y| y << … }) to stream it"
    end
  end
end
