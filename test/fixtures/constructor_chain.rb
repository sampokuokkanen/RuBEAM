# `super` in an initialize that only sets instance variables is written out where it's
# called (Compiler.Constructors); each of these does what the calls would.
def given
  yield
  "made"
rescue ArgumentError => e
  "#{e.class}: #{e.message[/\(given \d+, expected [\d.+]+\)/]}"
end
def ivars(o) = o.instance_variables.sort.map { |n| [n, o.instance_variable_get(n)] }

module One
  def initialize(...)
    super
    @one = nil
  end
end
module Two
  def initialize(*)
    @two = true
    super
  end
end
class Base
  def initialize
    @base = 1
    @two = :base
    super
  end
end
class Chain < Base
  include One
  include Two
  attr_writer :late
  def initialize(...)
    super
    self.late = false
  end
end
p ivars(Chain.new), given { Chain.new }, given { Chain.new(1) }, given { Chain.new(1, 2) }, given { Chain.new(a: 1) }
p given { Chain.new(**{}) }, given { Chain.new { 1 } }

# a writer a subclass has its own of is called
class Loud < Chain
  def late=(v)
    @late = [:loud, v]
  end
end
p ivars(Loud.new)

# arguments passed on, changed on the way, or given as literals
class Named
  def initialize(env, size)
    @env = env
    @size = size
  end
end
class Swapped < Named
  def initialize(size, env)
    super(env, size)
    @first = size
  end
end
class Same < Named
  def initialize(env, size)
    env = env + 1
    super
    @after = env
  end
end
class Fixed < Named
  def initialize = super("x", [])
end
p ivars(Swapped.new(1, 2)), ivars(Same.new(1, 2)), ivars(Fixed.new), given { Swapped.new(1) }, given { Fixed.new(1) }

# one that looks at what it forwards keeps its arguments
class Counting < Base
  def initialize(*args)
    super()
    @count = args.size
  end
end
class Forwarding < Named
  def initialize(*args, **kw, &blk)
    super(*args)
    @kw = kw
    @blk = blk&.call
  end
end
p ivars(Counting.new(1, 2, 3)), ivars(Forwarding.new(1, 2, z: 3) { 4 }), given { Forwarding.new(1) }

# more than assignments, or a super whose value is used: called
class Reads < Base
  def initialize(...)
    super
    @sum = @base + 1
    @list = [@sum]
  end
end
class Reader < Reads
  def initialize
    r = super
    @value = r.class
  end
end
class Maybe < Base
  def initialize(on)
    super() if on
    @on = on
  end
end
p ivars(Reads.new), Reader.new.instance_variable_defined?(:@value), ivars(Maybe.new(true)), ivars(Maybe.new(false))

# into a builtin class, also one the program adds a method to
class Hash
  def shout = "hash!"
end
class StandardError
  def loud = message.upcase
end
class Err < StandardError
  def initialize(*)
    super
    @code = 5
  end
end
class Opts < Hash
  def initialize(*)
    super
    @o = 1
  end
end
p Err.new("bad").message, Err.new.message, Err.new("x").instance_variable_get(:@code), Opts.new(7)[:none], Opts.new.size, Opts.new.shout, Err.new("bad").loud

# each object has its own of a literal
class Lists
  def initialize
    @a = []
    @s = "s"
  end
  attr_accessor :a, :s
end
x = Lists.new
y = Lists.new
x.a << 1
x.s += "t"
p x.a, x.s, y.a, y.s

# a class under another name
module Names
  class Real
    def self.make(n) = new(n)
    def initialize(n) = @n = n
    attr_reader :n
  end
  Other = Real
  Third = ::Names::Real
  def self.all = [Other.new(1).n, Third.make(2).n, Other.name, Third::new(3).class]
end
p Names.all, Names::Other.new(4).n

# what a Hash subclass answers with its own methods
class Head < Hash
  def key?(k) = super(k.downcase)
  def [](k) = super(k.downcase)
end
class Odd < Hash
  def empty? = "own"
  def size = super + 100
end
h = Head.new
p h.empty?, h.size, h.key?("A"), h["A"]
h["a"] = nil
p h.empty?, h.length, h.key?("A"), h.any?
p Odd.new.empty?, Odd.new.size, Odd.new.length
Head.define_method(:empty?) { :later }
p h.empty?
