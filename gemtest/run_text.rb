require "text"

words = %w[kitten sitting saturday sunday rosettacode raisethysword
           corundum ruby elixir erlang beam immutable mutable value semantics
           levenshtein distance algorithm implementation unicode codepoint]
p Text::Levenshtein.distance("kitten", "sitting")
p words.map { |w| Text::Soundex.soundex(w) }
p words.map { |w| Text::Metaphone.metaphone(w) }
p words.map { |w| Text::PorterStemming.stem(w) }
p words.first(4).map { |w| Text::Metaphone.double_metaphone(w) }
p Text::WhiteSimilarity.similarity("FRANCE", "FRENCH")
