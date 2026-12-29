# RuBEAM: whether a job's arguments are JSON's own types is asked once for them all.
# Sidekiq looks up a lambda by the class of each value, which it still does to find the
# one to name in its error: 8.3 us a job -> 0.6.
module Sidekiq
  module JobUtil
    private
      alias __json_unsafe? json_unsafe?

      def json_unsafe?(item)
        __native__(:JSON, :round_trips?, item) ? nil : __json_unsafe?(item)
      end
  end
end
