# RuBEAM::Holder (shims only): copies of the object share its state.
require "rubeam/holder"

module Counting
  def bump
    @n += 1
    self
  end
  def memo = @memo ||= "made #{@n}"
end

class Conn
  include RuBEAM::Holder
  include Counting
  attr_accessor :open
  attr_reader :n, :log, :tx

  def initialize(n)
    @n = n
    @log = []
    @tx = Tx.new(self)
  end

  def twice
    yield self
    yield self
    @n
  end

  def in_block
    [1, 2].each { |i| @log << i }
    twice { |c| @n += 10 }
    @log
  end

  def set? = defined?(@later) ? true : false
  def set! = @later = 1
end

class SubConn < Conn
  def initialize(n)
    super
    @open = true
  end
end

class Tx
  include RuBEAM::Holder
  attr_accessor :state
  def initialize(conn) = @conn = conn
  def finish
    @state = :done
    @conn.bump
  end
end

class Plain
  include Counting
  attr_reader :n
  def initialize = @n = 0
end

def work(c)
  c.bump
  c.open = :yes
  nil
end

a = Conn.new(1)
b = a
work(a)
b.bump
p a.n, b.n, b.open
p a.memo, b.bump.memo
p a.in_block, b.n
a.tx.finish
p b.tx.state, b.n
p b.set?, (a.set!; b.set?)
d = a.dup
d.bump
p a.n, d.n
p a == b, a == d, a.equal?(b)
s = SubConn.new(5)
t = s
t.twice { |c| c.bump }
p s.n, t.open
[s].each { |x| x.open = false }
p t.open
h = { c: s }
h[:c].bump
p s.n
x = Plain.new
y = x
y.bump
p y.n

# a run of ivar writes is stored at once: the run's value is the last one, a
# later write of the same ivar wins, and a value naming self isn't deferred
class Batch
  include RuBEAM::Holder
  attr_reader :a, :b, :c, :me
  def initialize(a, b)
    @a = a
    @b = b
    @a = [a, b]
    @c = nil
  end
  def reset(x)
    @c = x
    @b = :reset
  end
  def selfish
    @a = 1
    @me = self
    @b = 2
  end
end
k = Batch.new(1, 2)
p k.a, k.b, k.c
p k.reset(9), k.b, k.c
p k.selfish, k.me.a, k.me.equal?(k)
class PlainBatch
  attr_reader :a, :b
  def initialize(a) = (@a = a; @b = [a])
end
q = PlainBatch.new(3)
p q.a, q.b

# Marshal takes the state along, and what's loaded is a copy with one of its own
conn = Conn.new(1)
data = Marshal.dump([conn, { again: conn }])
conn.bump
first, second = Marshal.load(data)
p [conn.n, first.n, second[:again].n]
first.bump
p [conn.n, first.n, second[:again].n, first.tx.class]
