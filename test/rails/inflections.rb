require "active_support"
require "active_support/inflector"
require "active_support/core_ext/string/inflections"
words = %w[star stars product person people Person child children sheep ox oxen mouse mice index vertex matrix quiz quizzes status alias bus buses tomato potato half wolf wife day city query house news analysis octopus octopi axis testis photo database movie shoe crisis zombie move sex man woman box church SHOP CamelCase two_words] + ["", " ", "a b", "é", "line\nbox", "12", "s"]
p words.map(&:pluralize), words.map(&:singularize), words.map(&:pluralize).map(&:singularize)
ActiveSupport::Inflector.inflections(:en) { |i| i.plural(/^(gem)$/i, '\1mata'); i.plural("ab", "AB"); i.singular(/(.)\1z$/, '\1'); i.uncountable "metadata"; i.irregular "cow", "kine" }
p words.map(&:pluralize), %w[gem gems ab cab cow kine metadata oozz].map { |w| [w.pluralize, w.singularize] }
ActiveSupport::Inflector.inflections(:fi) { |i| i.plural(/$/, "t"); i.plural(/nen$/, "set") }
ActiveSupport::Inflector.inflections(:es) { |i| i.plural(/$/, "s"); i.plural(/([^aeéiou])$/i, '\1es'); i.plural(/z$/, "ces"); i.plural(/(á|ó)n$/, "x"); i.plural(/q$/, "ques") }
p %w[talo nainen luz pared casa coq].map { |w| [w.pluralize(:fi), w.pluralize(:es), w.pluralize(:sv)] }
ActiveSupport::Inflector.inflections { |i| i.clear(:plurals) }
p words.first(4).map(&:pluralize)
ActiveSupport::Inflector.inflections { |i| i.clear }
p ActiveSupport::Inflector.inflections.plurals, "box".pluralize, "boxes".singularize
p :sym.to_s.pluralize, ActiveSupport::Inflector.pluralize(:post)
