require "text"

WORDS = %w[kitten sitting saturday sunday rosettacode raisethysword corundum ruby
           elixir erlang beam immutable mutable value semantics levenshtein distance
           algorithm implementation unicode codepoint generalization conditional
           happiness relational hopeful goodness electricity adjustable]

def bench(name)
  times = []
  r = nil
  7.times do
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    r = yield
    times << Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  end
  puts "#{name.ljust(18)} #{times.sort[3].round(4)}  #{r}"
end

def soundex_all(n) = (1..n).sum { WORDS.map { |w| Text::Soundex.soundex(w) }.size }
def metaphone_all(n) = (1..n).sum { WORDS.map { |w| Text::Metaphone.metaphone(w) }.join.size }
def dmeta_all(n) = (1..n).sum { WORDS.map { |w| Text::Metaphone.double_metaphone(w).first }.join.size }
def stem_all(n) = (1..n).sum { WORDS.map { |w| Text::PorterStemming.stem(w) }.join.size }
def white_all(n) = (1..n).sum { WORDS.each_cons(2).sum { |a, b| (Text::WhiteSimilarity.similarity(a, b) * 100).round } }
def lev_all(n) = (1..n).sum { WORDS.each_cons(2).sum { |a, b| Text::Levenshtein.distance(a, b) } }

bench("soundex") { soundex_all(300) }
bench("metaphone") { metaphone_all(100) }
bench("double_metaphone") { dmeta_all(100) }
bench("porter_stemming") { stem_all(100) }
bench("white_similarity") { white_all(100) }
bench("levenshtein") { lev_all(100) }
