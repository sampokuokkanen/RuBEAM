# `lambda(&:name)` and `proc(&blk)`: what is passed, as it is.
f = lambda(&:size)
p f.call("abc")
g = proc(&:upcase)
p g.call("a")
q = ->(x) { x + 1 }
p lambda(&q).call(1), lambda(&q).equal?(q), lambda(&q).lambda?
def blk(&b) = proc(&b)
p blk { |x| x * 2 }.call(4)
class T; def initialize = @app = lambda(&:length); def go(x) = @app.call(x); end
p T.new.go([1, 2])
begin; lambda; rescue ArgumentError => e; p e.message; end
begin; lambda(&nil); rescue ArgumentError => e; p e.message; end
