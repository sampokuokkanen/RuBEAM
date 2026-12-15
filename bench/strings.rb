# String building and hashing: interpolation, split, tally.
t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
words = %w[alpha beta gamma delta epsilon zeta eta theta]
lines = (0...200_000).map { |i| "#{words[i % 8]} #{words[(i * 7) % 8]} #{i % 13}" }
counts = lines.flat_map { |l| l.split(" ") }.tally
p counts.size, counts["alpha"], counts["7"]
p lines.map(&:upcase).select { |l| l.start_with?("B") }.size
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
