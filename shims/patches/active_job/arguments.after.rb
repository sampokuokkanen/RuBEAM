# RuBEAM: see base.after.rb
module ActiveJob
  module Arguments
    class << self
      # the arguments, their last Hash marked as keywords
      def __mark_keywords(serialized)
        *others, last = serialized
        return serialized unless last.is_a?(Hash) && last.key?(SYMBOL_KEYS_KEY)

        [*others, last.except(SYMBOL_KEYS_KEY).merge(RUBY2_KEYWORDS_KEY => last[SYMBOL_KEYS_KEY])]
      end
    end
  end
end
