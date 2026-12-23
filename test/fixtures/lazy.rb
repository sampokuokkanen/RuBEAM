r = [1, 2, 3, 4].lazy.map { |x| puts "m#{x}"; x * 2 }.select { |x| puts "s#{x}"; x > 3 }
p r.first
p r.first(2)
p (1..Float::INFINITY).lazy.map { |x| x * x }.reject(&:even?).first(4)
p (1..).lazy.select { |x| x % 3 == 0 }.take(3).to_a
p %w[a ul b ol].lazy.grep(/^[uo]l$/).first, %w[a].lazy.grep(/z/).first
p [3, 1, nil, 2].lazy.compact.drop(1).force
p (1..10).lazy.take_while { |x| x < 4 }.to_a, (1..5).lazy.drop_while { |x| x < 4 }.to_a
p [1, 2].lazy.flat_map { |x| [x, x] }.to_a, [1, nil, 3].lazy.filter_map { |x| x && x + 1 }.to_a
p({ a: 1, b: 2 }.lazy.map { |k, v| [k, v + 1] }.to_a)
p [5, 6].lazy.each_with_index.to_a, [5, 6].lazy.with_index(1).map { |x, i| x * i }.to_a
p [1, 2, 3].lazy.include?(2), [1, 2, 3].lazy.map { |x| x + 1 }.sum, [4, 5].lazy.take(0).to_a
[1, 2].lazy.map { |x| x + 1 }.each { |x| p x }
