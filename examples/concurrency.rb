# Nothing is shared and nothing mutates, so concurrency is just... safe.
# spawn runs a block in its own BEAM process and returns a Future.

def slow_square(n)
  sleep 0.2
  n * n
end


data = (1..20).to_a

# 20 x 200ms of "work" in parallel — finishes in ~200ms, not 4s
squares = data.pmap { |n| slow_square(n) }
p squares.sum

# Futures can be passed around freely; values are immutable
config = { factor: 3 }
jobs = [1, 2, 3].map { |n| spawn { n * config[:factor] } }
p jobs.map(&:value)                 # => [3, 6, 9]
p Future.all(jobs)                  # await many

# Errors propagate to whoever awaits
f = spawn { raise ArgumentError, "bad input" }
begin
  f.value
rescue ArgumentError => e
  puts "caught from another process: #{e.message}"
end

# No data races are possible: each task got its own copy of `config`
# and there's no way to mutate it from anywhere.
