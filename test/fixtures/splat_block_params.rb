# a block with a splat takes a lone array apart, as one with two parameters does
rows = [[1, 2, 3], [4], []]
p rows.map { |a, *r| [a, r] }
p rows.map { |*r| r }
p rows.map { |a, *| a }
rows.each { |a, *r| p [a, r] }
p rows.select { |a, *r| r.empty? }
p rows.each_with_index.map { |a, *r| [a, r] }
p rows.flat_map { |a, *r| r }
p({ x: 1 }.map { |a, *r| [a, r] })
p rows.to_h { |a, *r| [a, r] }
def y1 = yield([1, 2])
def y2 = yield([1, 2], 3)
def y3 = yield(5)
y1 { |a, *r| p [a, r] }
y2 { |a, *r| p [a, r] }
y3 { |a, *r| p [a, r] }
y1 { |a, k: 1| p a }
y1 { |a, b = 3| p [a, b] }
y1 { |a = 3| p a }
y1 { |a, | p a }
p proc { |a, *r| [a, r] }.call([1, 2]), lambda { |a, *r| [a, r] }.call([1, 2])
s = 0
rows.each { |a, *r| s += r.size }
p s
y1 { |a, b = 7, *r| p [a, b, r] }
y1 { |a = 7, *r| p [a, r] }
y2 { |a, b = 7| p [a, b] }
y3 { |a, b = 7| p [a, b] }
p rows.map { |a, b = 0| [a, b] }, rows.map { |a, | a }
l = lambda { |a, b = 3| [a, b] }
p l.call([1, 2])
y1 { |a = 7, b = 8| p [a, b] }
y1 { |a = 7, b = 8, *r| p [a, b, r] }
y1 { |a, *r, k: 1| p [a, r, k] }
y1 { |a, b, k: 1| p [a, b, k] }
