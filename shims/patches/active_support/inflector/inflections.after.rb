
# corundum: the block configures a copy of the locale's Inflections (values,
# not shared objects); it's yielded from a variable, which the block's changes
# come back to, and stored back in the per-locale cache
module ActiveSupport
  module Inflector
    extend self

    class Inflections
      def self.__store(locale, inst)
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
