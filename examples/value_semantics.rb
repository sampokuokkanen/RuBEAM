# In Corundum there is no shared mutable state. "Mutating" syntax rebinds
# the variable; the value itself never changes, so aliasing can't bite.

a = [1, 2]
b = a
b << 3
p a          # => [1, 2]      (in MRI: [1, 2, 3])
p b          # => [1, 2, 3]

config = { env: "dev" }
defaults = config
config[:debug] = true
p defaults   # => {env: "dev"}
p config     # => {env: "dev", debug: true}

s = "hello"
t = s
t << " world"
puts s       # => hello
puts t       # => hello world

words = %w[pear apple fig]
sorted = words
sorted.sort!
p words      # => ["pear", "apple", "fig"]
p sorted     # => ["apple", "fig", "pear"]

# Equality is structural: two equal values are the same value.
p [1, [2, 3]] == [1, [2, 3]]
p "abc".object_id == "abc".object_id   # => true: identity == value

# Mutating a temporary has no variable to rebind, so it's an error:
begin
  [1, 2].push(3).push(4)
  [3, 1, 2].sort!
rescue ImmutableError => e
  puts "ImmutableError: #{e.message}"
end
