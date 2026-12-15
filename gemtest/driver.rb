words = %w[kitten sitting saturday sunday rosettacode raisethysword
           corundum ruby elixir erlang beam immutable mutable value semantics
           levenshtein distance algorithm implementation unicode codepoint]
pairs = []
words.each { |a| words.each { |b| pairs << [a, b] } }

t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
total = 0
capped = 0
r = 0
while r < 60
  pairs.each do |a, b|
    total += Text::Levenshtein.distance(a, b)
    capped += Text::Levenshtein.distance(a, b, 3)
  end
  r += 1
end
p [pairs.size, total, capped]
p Text::Levenshtein.distance("kitten", "sitting"), Text::Levenshtein.distance("ünïcödé", "unicode")
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
