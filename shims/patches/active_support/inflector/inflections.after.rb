
# rubeam: the block configures a copy of the locale's Inflections (values,
# not shared objects); it's yielded from a variable, which the block's changes
# come back to, and stored back in the per-locale cache
require "concurrent/map"

module ActiveSupport
  module Inflector
    extend self

    class Inflections
      class Uncountables
        def __ready = (build_pattern if @pattern.nil?)
      end

      # (the pattern of the uncountable words is made here: `uncountable?` would keep it in
      # the copy it was asked of, and make it again for each word, 30 us)
      def __ready
        @uncountables.__ready
        # (a map every process sees stays in memory until it's emptied)
        @__words&.clear
        @__words = Concurrent::Map.new
      end

      # words already made plural or singular, until the inflections change
      attr_reader :__words

      def self.__store(locale, inst)
        inst.__ready
        if locale == :en
          @__en_instance__ = inst
        else
          @__instance__[locale] = inst
        end
      end
    end

    def inflections(locale = :en)
      if block_given?
        inst = Inflections.instance(locale)
        yield inst
        Inflections.__store(locale, inst)
        inst
      else
        Inflections.instance_or_fallback(locale)
      end
    end
  end
end
