# parameters after a splat in a block
def y1 = yield([1, 2, 3])
def y3 = yield(1, 2, 3)
def y2 = yield(1, 2)
def y0 = yield
p y1 { |*, a| a }, y1 { |*a, b| [a, b] }, y1 { |a, *b, c| [a, b, c] }, y1 { |a, *b, c, d| [a, b, c, d] }
p y3 { |*, a| a }, y3 { |*a, b| [a, b] }, y3 { |a, *b, c| [a, b, c] }, y3 { |a, *b, c, d| [a, b, c, d] }
p y2 { |*, a| a }, y2 { |*a, b| [a, b] }, y2 { |a, *b, c| [a, b, c] }, y2 { |a, *b, c, d| [a, b, c, d] }
p y0 { |*, a| a }, y0 { |*a, b| [a, b] }, y0 { |a, *b, c| [a, b, c] }, y0 { |a, *b, c, d| [a, b, c, d] }
p y3 { |*a, (b, c)| [a, b, c] }, [[1, [2, 3]]].map { |*a, (b, c)| [a, b, c] }
{ a: 1, b: 2 }.each { |*k, v| p [k, v] }
p proc { |*, a, k: 2| [a, k] }.call(1, 2, k: 3)
c = :outer
sum = 0
y3 { |*, c| sum += c }
p c, sum
d = :outer
[[1, 2]].each { |(d, e)| p d }
p d
[[1, [2, 3]]].each { |a, (d, *c)| [5].each { |d| p d }; p d, c; [7].each { d += _1 }; p d }
p c, d
