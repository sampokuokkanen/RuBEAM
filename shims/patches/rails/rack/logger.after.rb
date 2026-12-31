# rubeam: the request's instrumentation is finished when its body is closed, after call_app has returned: the block
# there has a copy of the handle, and finishes a copy of its own (once, so nothing asks what became of it).
module Rails
  module Rack
    class Logger
      private
        def finish_request_instrumentation(handle, logger_tag_pop_count)
          finished = handle
          finished.finish
          logger.pop_tags(logger_tag_pop_count) if logger.respond_to?(:pop_tags) && logger_tag_pop_count > 0
          ActiveSupport::LogSubscriber.flush_all!
        end
    end
  end
end
