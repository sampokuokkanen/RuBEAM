h = Hash.new { |hh, k| hh[k] = [] }
[3, 1, 3, 2, 1].each_with_index { |x, i| h[x] << i }
p h, h.fetch(99, :none), h.keys
g = [[0, 0], [0, 0]]
g[1][0] = 5
g[0] << 9
p g
c = Hash.new(0)
"hello".each_char { |ch| c[ch] += 1 }
p c
i = 0
r = loop do
  i += 1
  next if i == 2
  break i * 10 if i > 3
end
p i, r
a = [5, 6, 7, 8, 9, 10, 11, 12]
p a.each_with_index.map { |v, i| v * i }
p a.reject.with_index { |_, i| i % 3 == 1 }
p a.map.with_index { |v, i| v + i }
p a.select.with_index { |v, i| i.even? }
p (1..3).each_with_index.map { |v, i| [v, i] }
x = 7
y = (x * 1103515245 + 12345) % 2147483648
p y, y >> 16
