# RuBEAM: whether a job's arguments are JSON's own types is asked once for them all.
# Sidekiq looks up a lambda by the class of each value, which it still does to find the
# one to name in its error: 8.3 us a job -> 0.6.
module Sidekiq
  module JobUtil
    alias __verify_json verify_json

    # RuBEAM: push_bulk verifies inside the middleware's block the Hash it had before
    # them; it's what they made of it that is sent.
    def verify_json(item)
      had, now = Thread.current[Middleware::Chain::RUNNING]
      __verify_json(had && had == item ? now : item)
    end

    private
      alias __json_unsafe? json_unsafe?

      def json_unsafe?(item)
        __native__(:JSON, :round_trips?, item) ? nil : __json_unsafe?(item)
      end
  end
end
