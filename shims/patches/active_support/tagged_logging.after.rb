# RuBEAM: a logger is a value, and its tags belong to the one it was made as,
# in all its copies (a request has one, a block another). Rails finds them by the
# formatter's object_id, which its copies here don't share and equal formatters
# do, and changes the array it finds in place. So the tags are kept, for each
# thread, under a number given to the formatter when it's extended, and put back
# when they change. The tags of `logger.tagged("job")` without a block are the
# formatter's own (`__first_tags`), for every thread.
module ActiveSupport
  module TaggedLogging
    module Formatter # :nodoc:
      def self.extended(formatter)
        formatter.__tags_key ||= __native__(:Pool, :token)
      end

      attr_accessor :__tags_key, :__first_tags

      def tagged(*tags)
        pushed_count = push_tags(*tags).size
        yield self
      ensure
        pop_tags(pushed_count) if pushed_count
      end

      def push_tags(*tags)
        tags = tags.flatten.reject(&:blank?)
        IsolatedExecutionState[[:__tags, @__tags_key]] = current_tags + tags
        tags
      end

      def pop_tags(count = 1)
        tags = current_tags
        kept = [tags.size - count, 0].max
        IsolatedExecutionState[[:__tags, @__tags_key]] = tags.take(kept)
        tags.drop(kept)
      end

      def clear_tags!
        IsolatedExecutionState[[:__tags, @__tags_key]] = []
      end

      def current_tags = IsolatedExecutionState[[:__tags, @__tags_key]] || @__first_tags || []

      # (made each time, to format with: tags are pushed through the formatter)
      def tag_stack
        stack = TagStack.new
        stack.push_tags(current_tags)
        stack
      end
    end

    # (the formatter is extended before the logger is given it: a BroadcastLogger's
    # is its first logger's, asked for each time, so a change to it has nowhere to go)
    def self.new(logger)
      logger = logger.clone
      formatter = logger.formatter ? logger.formatter.clone : ActiveSupport::Logger::SimpleFormatter.new
      formatter.extend Formatter
      logger.formatter = formatter
      logger.extend(self)
    end

    def tagged(*tags)
      if block_given?
        formatter.tagged(*tags) { yield self }
      else
        logger = ActiveSupport::TaggedLogging.new(self)
        # (what LocalTagStorage is for: tags apart from those of this logger)
        formatter = logger.formatter
        formatter.__tags_key = __native__(:Pool, :token)
        formatter.__first_tags = (self.formatter.current_tags + tags.flatten).reject(&:blank?)
        logger.formatter = formatter
        logger
      end
    end
  end
end
