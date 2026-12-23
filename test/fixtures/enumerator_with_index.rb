p [1, 2].each.with_index { |x, i| nil }, [1, 2].each.with_index(1) { |x, i| break i if i == 2; 7 }, [1, 2].each_with_index { nil }, [3, 4].map.with_index { |x, i| x * i }
p [1, 2].each.with_index { |x, i| next 5 }, [5, 6].each_with_index.map { |x, i| x + i }, [5, 6].select.with_index { |x, i| i == 1 }
p [1, 2].reverse_each.with_index { |x, i| p [x, i] }, [1, 2].each.map { |x| x + 1 }, [1, 2].each.size, [3, 4].each.with_index.to_a, [1, 2].each.with_index(1).map { |x, i| x * i }
