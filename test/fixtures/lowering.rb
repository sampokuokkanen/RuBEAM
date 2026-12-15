# Compile-time lowering (Corundum.Lower, Namespaces): @@vars, module state, mattr_*/thread_mattr_*,
# delegate / delegate_missing_to, redefinition + alias chains, include in modules, unrolled
# define_method / class_eval, prepend. Recorded with: ruby -I <activesupport>/lib -ractive_support
#   -ractive_support/core_ext/module/{attribute_accessors,attribute_accessors_per_thread,delegation} -rmonitor
class Counter
  @@count = 0
  def self.bump = (@@count += 1)
  def count = @@count
  def self.reset! = (@@count = 0)
end
Counter.bump; Counter.bump
p Counter.new.count
module Registry
  @items = []
  @@name = "reg"
  @@cache ||= {}
  def self.add(x) = (@items = @items + [x])
  def self.items = @items
  def self.name2 = @@name
  def self.cache = @@cache
end
Registry.add(1); Registry.add(2)
p Registry.items, Registry.name2, Registry.cache
module Cfg
  mattr_accessor :level, default: 3
  mattr_reader :tag, instance_reader: false do
    "t" * 2
  end
  mattr_writer :sink
  def self.sink_value = @@sink
end
class Host
  include Cfg
end
Cfg.level = 5
Cfg.sink = :out
p Cfg.level, Host.new.level, Cfg.tag, Cfg.sink_value, Host.new.respond_to?(:tag)
module Req
  thread_mattr_accessor :current, default: :none
end
p Req.current
Req.current = :me
p Req.current

class Box
  attr_accessor :items, :meta
  def initialize = (@items = [3, 1, 2]; @meta = nil)
  delegate :size, :first, :sort, :[], to: :items
  delegate :size, to: :items, prefix: true
  delegate :name, to: :meta, allow_nil: true
  delegate :inspect, to: :@items, prefix: :raw
end
b = Box.new
p b.size, b.first, b.sort, b[1], b.items_size, b.name, b.raw_inspect
module Conf
  def self.level = 4
end
module Front
  class << self
    delegate :level, to: :Conf
  end
end
p Front.level
class Wrapper
  def initialize(t) = (@t = t)
  delegate_missing_to :@t
end
w = Wrapper.new("hello")
p w.upcase, w.respond_to?(:length), w.respond_to?(:nope)

class Greeter
  def hi = "hi"
  def self.make = "made"
end
class Greeter
  alias_method :hi_without_shout, :hi
  def hi_with_shout = hi_without_shout.upcase + "!"
  alias_method :hi, :hi_with_shout
  class << self
    alias_method :make_without_log, :make
    def make = "logged " + make_without_log
  end
end
class Greeter
  def hi_without_shout = "hey"
end
p Greeter.new.hi, Greeter.make, Greeter.new.hi_without_shout
class Base
  def cmp = "base"
end
class Kid < Base
  def cmp = "kid1"
end
class Kid
  def cmp = "kid2 " + super
end
p Kid.new.cmp
module A
  def a = "a"
  def shared = "A"
end
module B
  include A
  def b = a + "b"
  def shared = "B"
end
module C
  include B
end
class K
  include C
end
k = K.new
p k.a, k.b, k.shared
class Chars
  def initialize(s) = (@s = s)
  attr_reader :s
  def reverse = Chars.new(@s.reverse)
  def upcase = Chars.new(@s.upcase)
  %w(reverse upcase).each do |method|
    define_method("#{method}!") do |*args|
      @s = public_send(method, *args).s
      self
    end
  end
end
c = Chars.new("abc")
c.reverse!
p c.s
c.upcase!
p c.s
class TW
  def initialize(t) = (@t = t)
  def time = @t
  %w(year month).each do |method_name|
    class_eval <<-EOV, __FILE__, __LINE__ + 1
      def #{method_name}    # def month
        time.#{method_name} #   time.month
      end                   # end
    EOV
  end
end
Pt = Struct.new(:year, :month)
w = TW.new(Pt.new(2024, 5))
p w.year, w.month
module Fmt
  def to_fs(format = :default)
    format == :db ? "BETWEEN #{self.begin} AND #{self.end}" : to_s
  end
  alias_method :to_formatted_s, :to_fs
end
Range.prepend(Fmt)
class Greeter2
  def hi(n) = "hi #{n}"
end
module Loud2
  def hi(n) = super.upcase + "!"
end
Greeter2.prepend(Loud2)
class Q3
  prepend Loud2
  def hi(n) = "q #{n}"
end
p (1..3).to_fs(:db), (1..3).to_fs, (1..2).to_formatted_s(:db), Greeter2.new.hi("a"), Q3.new.hi("b")

class Cfg2
  @zone = "UTC"
  class << self
    attr_accessor :zone
  end
end
module M
  class Box
    def self.v=(x)
      @v = x
    end
    def self.v = @v
  end
end
old, ::Cfg2.zone = ::Cfg2.zone, "JST"
p old, Cfg2.zone
a, M::Box.v = 1, 2
p a, M::Box.v
x, y = 3, 4
p x + y
(yy, m, dd) = "2024-05-06".match(/^(-?\d{4})-(\d{1,2})-(\d{1,2})/).captures.map { |x| x.to_i }
p yy, m, dd
"abcdefghijkl" =~ /(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)/
p $10, $12, $1
p (1 + 2)
class P
  def initialize = (@pos = 0)
  def bump = (@pos += 1; :b)
  def r1(v)
    return bump if v == 1
    :no
  end
  def r2(v)
    if v == 1
      return bump
    end
    :no
  end
  def r3(v)
    case v
    when 1 then bump
    else :no
    end
  end
  def go(m) = (@pos = 0; x = send(m, 1); [x, @pos])
  def go1 = (@pos = 0; x = r1(1); [x, @pos])
  def go2 = (@pos = 0; x = r2(1); [x, @pos])
  def go3 = (@pos = 0; x = r3(1); [x, @pos])
end
q = P.new
p q.go1, q.go2, q.go3
m = Mutex.new
p m.synchronize { 1 + 1 }, m.locked?
q = Queue.new
q << 1 << 2
p q.pop, q.size, q.empty?
class Cache
  include MonitorMixin
  def initialize
    super()
    @h = {}
  end
  def put(k, v) = synchronize { @h[k] = v }
  def get(k) = synchronize { @h[k] }
end
c = Cache.new
c.put(:a, 1)
p c.get(:a), Thread::Mutex.new.synchronize { :ok }

class Fetch
  def initialize = (@tries = 0)
  def get
    begin
      @tries += 1
      raise ArgumentError, "flaky" if @tries < 3
      "ok after #{@tries}"
    rescue ArgumentError
      retry
    end
  end
end
p Fetch.new.get
attempts = 0
r = begin
  attempts += 1
  raise "x" if attempts < 4
  attempts * 10
rescue => e
  retry if attempts < 2
  -1
end
p r, attempts
class Time
  class << self
    def ===(other) = super || other == :fake
  end
end
p Time === Time.now, Time === :fake, Time === 3

a = 0
begin
  a += 1
  raise "x"
rescue
  p a
end
p a
