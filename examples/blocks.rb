# Blocks capture *values*, not variables. A block that can escape (a lambda, a
# proc you store, a `map` result) can't reach out and change the scope that
# created it — return a value instead.

total = 0
begin
  [1, 2, 3].map { |x| total += x }
rescue ImmutableError => e
  puts "ImmutableError: #{e.message}"
end

# Blocks of builtin iterators (times/upto/downto/each/each_with_index) run right
# there and can't escape, so they behave like loop bodies and may rebind locals:
total = 0
[1, 2, 3].each { |x| total += x }
puts total                                   # => 6

total = [1, 2, 3].sum
puts total                                   # => 6

# Loops in the *same* scope can still rebind locals (like Elixir's reassign):
i = 0
acc = []
while i < 5
  acc << i * i
  i += 1
end
p acc                                        # => [0, 1, 4, 9, 16]

# Idiomatic: build values with expressions
counts = %w[a b a c b a].tally
p counts                                     # => {"a" => 3, "b" => 2, "c" => 1}

by_len = %w[ox cat dog bird].group_by(&:length)
p by_len                                     # => {2 => ["ox"], 3 => ["cat", "dog"], 4 => ["bird"]}

fibs = (1..10).reduce([0, 1]) { |acc, _| acc + [acc[-1] + acc[-2]] }
p fibs.take(12)

# Closures snapshot their environment
x = 10
add_x = ->(n) { n + x }
x = 1000
p add_x.(5)                                  # => 15 (MRI: 1005)

# Functions compose
inc = ->(n) { n + 1 }
dbl = ->(n) { n * 2 }
p (inc >> dbl).(3)                           # => 8
p [1, 2, 3].map(&(dbl << inc))               # => [4, 6, 8]

add = ->(a, b, c) { a + b + c }.curry
p add[1][2][3]                               # => 6
