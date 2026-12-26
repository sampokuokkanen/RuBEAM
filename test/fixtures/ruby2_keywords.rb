# keywords passed on through *args by a ruby2_keywords method
class Real
  def call(*args, **opts) = [args, opts]
  def pos(*args) = args
end
class Base
  def sup(*args, **o) = [:base, args, o]
end
class A < Base
  def x(*args, &b) = Real.new.call(*args, &b)
  ruby2_keywords :x
  ruby2_keywords def y(*args) = Real.new.call(:y, *args)
  ruby2_keywords def z(*args) = (args.last.is_a?(Hash) ? [args.size, Real.new.call(*args)] : 0)
  ruby2_keywords def mm(name, *args) = Real.new.public_send(name, *args)
  ruby2_keywords def blk(*args) = [1].map { |i| Real.new.call(i, *args) }
  ruby2_keywords def list(*args) = [*args, args]
  ruby2_keywords def pos(*args) = Real.new.pos(*args)
  ruby2_keywords def sup(*args) = super
  ruby2_keywords def sup2(*args) = Real.new.call(*args, 9)
  ruby2_keywords def method_missing(name, *args) = Real.new.call(name, *args)
  def respond_to_missing?(*) = true
  def plain(*args) = Real.new.call(*args)
  def guarded(*args) = Real.new.call(*args)
  ruby2_keywords :guarded if respond_to?(:ruby2_keywords, true)
end
a = A.new
p a.x(1, a: 2), a.x(1, {a: 2}), a.x(1), a.x, a.x(**{})
p a.y(b: 1), a.z(1, c: 1), a.z(1), a.mm(:call, 3, d: 4), a.mm(:pos, 3, d: 4), a.blk(e: 5)
p a.list(1, f: 2), a.pos(1, g: 2), a.sup(1, h: 2), a.sup2(1, i: 2)
p a.anything(1, j: 2), a.plain(1, k: 6), a.guarded(1, l: 7), a.x("s" => 1)
p a.method(:x).parameters, a.method(:mm).arity
