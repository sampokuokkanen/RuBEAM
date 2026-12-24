# each_with_object with an index: the memo is changed in the block, as in Rails' grouped calculations
p %w[a b].each_with_object({}).with_index { |(x, h), i| h[x] = i }
p %w[a b].each_with_object([]).with_index(1) { |(x, acc), i| acc << x * i }
p %w[a b c].each_with_object({}).each_with_index { |(x, h), i| next if i == 1; h[i] = x }
p({ a: 1, b: 2 }.each_with_object({}).with_index { |((k, v), h), i| h[v] = [k, i] })
rows = [[1, 2], [3, 4]].map! { |row| %w[x y].each_with_object({}).with_index { |(name, hash), i| hash[name] = row[i] } }
p rows
def f(keys)
  q = Hash.new { |h, k| h[k] = [] }
  keys.each_with_object(q) { |k, h| h[k] << 1 }
  q
end
p f([1, 2, 1])
