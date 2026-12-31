# gem: i18n
# RuBEAM: I18n::Locale::Fallbacks with its mappings and defaults kept natively
# (RuBEAM.Native.I18nFallbacks), under an id the object holds. The gem keeps
# them in the object and caches what it computes in itself (it's a Hash), and
# `I18n.fallbacks.map(ca: :"es-ES")` changes the object I18n.fallbacks returns:
# under value semantics those changes went to a copy. Here every copy, in every
# process, sees them, as in Ruby. Lookups compute natively with Tag::Simple (the
# default); with another tag implementation, Ruby's compute below runs.
module I18n
  module Locale
    class Fallbacks < Hash
      def initialize(*mappings)
        @id = __native__(:I18nFallbacks, :new)
        map(mappings.pop) if mappings.last.is_a?(Hash)
        self.defaults = mappings.empty? ? [] : mappings
      end

      def defaults=(defaults)
        __native__(:I18nFallbacks, :set_defaults, @id, defaults.flat_map { |default| compute(default, false) })
      end

      def defaults
        __native__(:I18nFallbacks, :defaults, @id)
      end

      def [](locale)
        raise InvalidLocale.new(locale) if locale.nil?
        raise Disabled.new('fallback#[]') if locale == false
        locale = locale.to_sym
        if I18n::Locale::Tag.implementation == I18n::Locale::Tag::Simple
          __native__(:I18nFallbacks, :get, @id, locale)
        else
          __native__(:I18nFallbacks, :cached, @id, locale) || __native__(:I18nFallbacks, :keep, @id, locale, compute(locale))
        end
      end

      def map(*args, &block)
        if args.count == 1 && !block_given?
          args.first.each do |from, to|
            __native__(:I18nFallbacks, :map, @id, from.to_sym, Array(to).map(&:to_sym))
          end
        else
          __native__(:I18nFallbacks, :mappings, @id).map(*args, &block)
        end
      end

      def empty?
        __native__(:I18nFallbacks, :empty?, @id)
      end

      def inspect
        "#<#{self.class.name} @map=#{__native__(:I18nFallbacks, :mappings, @id).inspect} @defaults=#{defaults.inspect}>"
      end

      protected

      def compute(tags, include_defaults = true, exclude = [])
        result = []
        Array(tags).each do |tag|
          tags = I18n::Locale::Tag.tag(tag).self_and_parents.map! { |t| t.to_sym } - exclude
          result += tags
          tags.each do |_tag|
            mapped = __native__(:I18nFallbacks, :mapped, @id, _tag)
            result += compute(mapped, false, exclude + result) if mapped
          end
        end

        result.push(*defaults) if include_defaults
        result.uniq!
        result.compact!
        result
      end
    end
  end
end
