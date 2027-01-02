# Every count of arguments a method can be given, for each kind of parameters: the usual ones are matched as patterns
def tried
  yield
rescue ArgumentError => e
  e.message.sub(/ in '.*/, "").sub(/wrong number of arguments \(given (\d+), expected (\S+)\)/, 'count \1 \2')
end
class K
  def rest(*xs) = xs
  def rest1(a, *xs) = [a, xs]
  def opt_rest(a, b = a, c = [b], *xs) = [a, b, c, xs]
  def kws(a, k: 1, j: k + 1) = [a, k, j]
  def need(a, k:, j: 2) = [a, k, j]
  def only(k: 5) = k
  def all(a, b = 2, *r, k: 3, **o, &blk) = [a, b, r, k, o, blk&.call]
  def opts(**o) = o
  def opt_kw(a = 1, k: a) = [a, k]
  def last(*r, z) = [r, z]
  def post_opt(a, b = 2, *r, y, z) = [a, b, r, y, z]
  def no_rest(a, b = 2, c = 3, z) = [a, b, c, z]
  def post_kw(*r, z, k: 1) = [r, z, k]
  def one(h) = h
  def rest_h(*xs) = (xs << :more; xs)
  def grow(*xs) = xs.push(4).size
  def nothing(*) = :ok
  def fwd(*, **, &) = all(*, **, &)
  def old(*args) = args.last.is_a?(Hash) ? [:hash, args] : args
  def nils(a, *b, k: nil) = [a, b, k]
end
class Sub < K
  def rest(*xs) = super
  def kws(a, k: 10, **) = super
  def rest1(a, *xs) = super(a, *xs, :sub)
end
[K.new, Sub.new].each do |k|
  p k.rest, k.rest(1), k.rest(1, 2), k.rest([1]), k.rest(nil), k.rest(a: 1), k.rest(1, a: 1), k.rest({ a: 1 }), k.rest(*[1, 2], 3), k.rest(**{})
  p tried { k.rest1 }, k.rest1(1), k.rest1(1, 2, 3), k.rest1(x: 1), k.rest1(1, x: 1)
  p tried { k.opt_rest }, k.opt_rest(1), k.opt_rest(1, 2), k.opt_rest(1, 2, 3), k.opt_rest(1, 2, 3, 4, 5), k.opt_rest(1, k: 2)
  p tried { k.kws }, k.kws(1), k.kws(1, k: 5), k.kws(1, j: 5), k.kws(1, j: 5, k: 6), k.kws({ k: 7 }), tried { k.kws(1, { k: 7 }) }, tried { k.kws(1, 2) }, k.kws(1, **{}), k.kws(1, **{ k: 8 })
  p tried { k.need(1) }, k.need(1, k: 2), tried { k.need(1, j: 2) }, tried { k.need(1, k: 2, z: 3) }, k.need(1, k: nil)
  p k.only, k.only(k: 1), k.only(**{ k: 2 }), tried { k.only(1) }, tried { k.only(z: 1) }, tried { k.only({ k: 1 }) }
  p k.all(1), k.all(1, 3), k.all(1, 3, 4, 5), k.all(1, k: 4), k.all(1, z: 4) { :b }, k.all({ k: 1 }), k.all(1, "s" => 2, k: 9), tried { k.all }
  p k.opts, k.opts(a: 1), k.opts(**{}), k.opts("s" => 1), tried { k.opts(1) }
  p k.opt_kw, k.opt_kw(3), k.opt_kw(k: 4), k.opt_kw(3, k: 4), tried { k.opt_kw(1, 2) }
  p k.last(1), k.last(1, 2, 3), k.last(a: 1), tried { k.last }, k.one(a: 1), k.one({ b: 1 })
  p (0..6).map { |n| tried { k.post_opt(*Array.new(n) { |i| i }) } }, (0..5).map { |n| tried { k.no_rest(*Array.new(n) { |i| i }) } }, k.post_opt(1, 2, x: 3)
  p k.post_kw(1), k.post_kw(1, 2, k: 3), tried { k.post_kw(k: 3) }
  given = [1, 2]
  p k.rest_h(*given), given, k.grow, k.grow(*given), given, k.nothing, k.nothing(1, 2), k.fwd(1, 2, 3, k: 4, z: 5) { 6 }, k.fwd(1)
  p k.old(1), k.old(1, a: 2), k.old(a: 2), k.nils(1), k.nils(1, nil), k.nils(1, k: 3)
  p %i[rest rest1 kws only all opts opt_kw].map { |m| tried { k.send(m, 1) } }, %i[rest only opts opt_kw].map { |m| tried { k.public_send(m) } }, [1, 2].map(&k.method(:rest)), k.method(:kws).call(1, k: 2)
  p k.method(:rest1).arity, k.method(:kws).parameters.size
end
