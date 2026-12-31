# rubeam: a word's plural and singular are kept (Inflections#__version): going through the 33 rules
# took 20 us, and a page asks for the same few words. 2,000 of them, no longer than a name is.
module ActiveSupport
  module Inflector
    alias_method :__rails_apply_inflections, :apply_inflections
    private :__rails_apply_inflections

    private def apply_inflections(word, rules, locale = :en)
      inst = inflections(locale)
      version = inst.__version
      plural = rules.equal?(inst.plurals)
      unless version && word.instance_of?(String) && word.size < 64 && (plural || rules.equal?(inst.singulars))
        return __rails_apply_inflections(word, rules, locale)
      end

      name, key = [:inflected, locale], [plural, word]
      kept = __native__(:Memo, :get_few, name, version, key)
      return kept unless kept == :__missing__

      __native__(:Memo, :put_few, name, version, key, __rails_apply_inflections(word, rules, locale), 2000)
    end
  end
end
