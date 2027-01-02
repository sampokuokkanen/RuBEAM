p [[1, 2], [3, 4, 5]].map { |a, b = 9, c| [a, b, c] }
l = lambda { |a, b = 9, c| [a, b, c] }
p l.call(1, 2), l.call(1, 2, 3)
def y = yield(1, 2, 3, 4)
p y { |a, b = 5, *r, z| [a, b, r, z] }
def d(a, b = 2, (c, e)) = [a, b, c, e]
p d(1, [3, 4]), d(1, 5, [3, 4])
def y1 = yield(1)
def y2 = yield(1, 2)
def y3 = yield(1, 2, 3)
def y5 = yield(1, 2, 3, 4, 5)
def ya = yield([1, 2])
blk = proc { |a, b = 5, *r, z| [a, b, r, z] }
two = proc { |a = 6, b = 7, y, z| [a, b, y, z] }
p y1(&blk), y2(&blk), y3(&blk), y5(&blk), ya(&blk)
p y1(&two), y2(&two), y3(&two), y5(&two), ya(&two)
kw = proc { |a = :off, c, **o| [a, c, o] }
p kw.call(1), kw.call(1, 2), kw.call(1, k: 2), kw.call(1, 2, k: 3)
p l.arity, method(:d).arity, method(:d).parameters.map(&:first)
class Pg
  define_method(:pagy) { |paginator = :offset, collection, **options| [paginator, collection, options] }
end
p Pg.new.pagy([1]), Pg.new.pagy(:keyset, [1]), Pg.new.pagy([1], limit: 2), Pg.new.pagy(:calendar, [1], limit: 2)

class Pg
  %w[x y].each { |n| define_method("m_#{n}") { |a = 1, *r, z| [n, a, r, z] } }
  def risky(*a, z)
    Integer(z)
    a
  rescue ArgumentError
    [:rescued, a, z]
  ensure
    puts "ensured"
  end
  def defaults(a, b = (c = 4), z) = [a, b, c, z]
end
p Pg.new.m_x(3), Pg.new.m_y(1, 2, 3), Pg.new.risky(1, "q"), Pg.new.risky(1, 2, "3"), Pg.new.defaults(1, 2), Pg.new.defaults(1, 2, 3)
# lambdas and procs: a splat and then a parameter, and how many arguments a lambda takes
def told
  p yield
rescue ArgumentError => e
  puts "#{e.class}: #{e.message.sub(/ in '.*/, "")}"
end
after = lambda { |a, *b, c| [a, b, c] }
told { after.call(1, 2) }; told { after.call(1, 2, 3, 4) }; told { after.call(1) }; told { after.(*[1, 2, 3]) }
pr = proc { |a, *b, c| [a, b, c] }
told { pr.call(1, 2, 3) }; told { pr.call([1, 2]) }; told { pr.call(1) }; told { pr.call([1, 2, 3], 4) }; told { pr.call }
told { proc { |*a, b| [a, b] }.call([1, 2, 3]) }; told { [[1, 2], [3, 4, 5]].map { |*a, b| [a, b] } }; told { [[1, 2], [3, 4, 5]].map(&proc { |a, *, b| [a, b] }) }
p after.arity, pr.arity, after.parameters, pr.parameters, ->(a, b = 1, *c, d, e:, f: 2, **g) {}.parameters, after.lambda?
opt = ->(a, b = 9) { [a, b] }
told { opt.call }; told { opt.call(1) }; told { opt.call(1, 2) }; told { opt.call(1, 2, 3) }; told { opt.(nil) }
key = ->(a, k: 1) { [a, k] }
told { key.call(1, k: 2) }; told { key.call(1) }; told { key.call(1, 2) }; told { key.call({ a: 1 }) }; told { key.call({ a: 1 }, k: 3) }
told { ->(k: 1) { k }.call(5) }; told { ->(k: 1) { k }.call }; told { ->(*r, k: 1) { [r, k] }.call(5, k: 2) }; told { ->(&b) { b }.call(1) }; told { ->(a = 1, &b) { [a, b&.call] }.call { 3 } }
told { [1, 2].map(&->(x, y = 5) { [x, y] }) }; told { { a: 1 }.map(&->((k, v), z = 0) { [k, v, z] }) }
class Defined
  define_method(:x) { |a, b = 2| [a, b] }
  define_method(:y) { |a, *b, d| [a, b, d] }
end
c = Defined.new
told { c.x }; told { c.x(1, 2, 3) }; told { c.y(1) }; told { c.y(1, 2) }; told { proc { |a, b = 2| [a, b] }.call }
told { proc { |h, k: 1| [h, k] }.call({ a: 1 }) }
told { key.call(k: 2) }; told { ->(h, **o) { [h, o] }.call({ a: 1 }) }; told { proc { |h, k: 1| [h, k] }.call(k: 5) }; told { proc { |h, k: 1| [h, k] }.call({}) }
p proc { |*a, b, k: 1| }.parameters, proc { |*a, b, k: 1| }.arity

# nothing in them: nil, not the last parameter. And keyword defaults that read a trailing one
def empty(a = 1, b); end
p empty(7)
class Nothing
  define_method(:e) { |a = 1, b| }
  define_method(:x) { |*a, b| }
end
p Nothing.new.e(7), Nothing.new.x(1, 2), proc { |a = 1, b| }.call(3, 4), ->(a = 1, b) {}.call(5)
def late(a = 1, b, k: b) = [a, b, k]
p late(7), late(7, 8), late(7, k: 3)
def later(a = 1, *r, b, k: [b, a], j: k) = [a, r, b, k, j]
p later(7), later(1, 2, 3, 4), later(1, 2, j: 0)
p ->(a = 1, b, k: b) { [a, b, k] }.call(7), proc { |a = 1, b, k: b| [a, b, k] }.call(7)
class Late
  define_method(:k) { |a = 1, b, k: b| [a, b, k] }
end
p Late.new.k(9)

# named as they were written, where an outer variable has the name
z = 100
p proc { |a = 0, z| }.parameters, ->(a, *b, z) {}.parameters, proc { |z, (b, c)| }.parameters, lambda { |x, k: 1, &z| }.parameters
p proc { |a = 0, z| z }.call(1, 2), z
__destructure_z = 100
p proc { |a = 0, __destructure_z| }.parameters, proc { |(a, b), c| }.parameters
