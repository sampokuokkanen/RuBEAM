# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder), as
# for controllers. The callbacks, the rescue_from and discard_on handlers and
# the queue adapter all hold the job that's being performed, and change it
# (executions, successfully_enqueued, what the job itself sets).
require "rubeam/holder"

module ActiveJob
  class Base
    include RuBEAM::Holder

    # ActiveJob keeps a job's arguments as an array, whose last Hash is marked as keywords
    # (Hash.ruby2_keywords_hash) when it was passed as them. A Hash is a value here, with no
    # mark: the job remembers it, and writes it in what's stored as Ruby does, so that a
    # worker on either can run the job.
    def initialize(*arguments, **kwargs)
      super
      @passed_keywords = !kwargs.empty?
    end

    def __passed_keywords? = @passed_keywords

    private
      def serialize_arguments(arguments)
        serialized = Arguments.serialize(arguments)
        @passed_keywords ? Arguments.__mark_keywords(serialized) : serialized
      end

      def deserialize_arguments(serialized)
        last = serialized.last
        @passed_keywords = last.is_a?(Hash) && last.key?(Arguments::RUBY2_KEYWORDS_KEY)
        Arguments.deserialize(serialized)
      end
  end
end
