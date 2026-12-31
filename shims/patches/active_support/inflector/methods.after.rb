# rubeam: a word's plural and singular are kept (Inflections#__words): going through the 33 rules
# took 20 us, and a page asks for the same few words. 2,000 of them, no longer than a name is.
module ActiveSupport
  module Inflector
    alias_method :__rails_apply_inflections, :apply_inflections
    private :__rails_apply_inflections

    private def apply_inflections(word, rules, locale = :en)
      inst = inflections(locale)
      words = inst.__words
      plural = rules.equal?(inst.plurals)
      unless words && word.instance_of?(String) && word.size < 64 && (plural || rules.equal?(inst.singulars))
        return __rails_apply_inflections(word, rules, locale)
      end

      key = [plural, word]
      words[key] || begin
        result = __rails_apply_inflections(word, rules, locale)
        # (counting them goes through them all: once it's full, that's noted)
        unless words[:full]
          words.size < 2000 ? words[key] = result : words[:full] = true
        end
        result
      end
    end
  end
end
