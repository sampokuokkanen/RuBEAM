# super through several included modules' versions of a method
module A
  def initialize
    super
    @log = [:a]
  end
  def foo(*) = [:a]
end

module B
  def initialize(*)
    super
    @log << :b
  end
  def foo(*) = super + [:b]
end

module C
  def foo(*) = super + [:c]
end

class Own
  include A
  include B, C
  attr_reader :log
  def initialize(x)
    super()
    @log << x
  end
  def foo(x) = super() + [x]
end

class Sub < Own
  def initialize(...)
    super
    @log << :sub
  end
  def foo(x) = super + [:sub]
end

p Own.new(1).log, Own.new(1).foo(2)
p Sub.new(1).log, Sub.new(1).foo(2)

class NoOwn
  include A
  include B, C
  attr_reader :log
end
p NoOwn.new.log, NoOwn.new.foo

# a module that includes others, with and without its own version
module Both
  include A
  include B
  include C
end
module Over
  include A
  include B
  def foo(*) = super + [:over]
end
class D; include Both; end
class E; include Over; def foo = super + [:e]; end
class F
  include Over
  include C
  def foo = super + [:f]
end
p D.new.foo, E.new.foo, F.new.foo

module Stop
  def foo(*) = [:stop]
end
class G
  include A
  include Stop
  include C
  def foo = super + [:g]
end
p G.new.foo
