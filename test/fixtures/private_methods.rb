def t(l)
  r = yield
  puts "#{l}: #{r.inspect}"
rescue NoMethodError => e
  puts "#{l}: #{e.class} #{e.message}"
end
class Counter
  attr_reader :n
  def initialize; @n = 0; end
  def up(o = nil) = (bump; bump(2); @n)
  def up_other(o) = o.pbump
  def fill(list) = add(list)
  def self.make = new
  private
  def bump(by = 1) = @n += by
  def add(list) = list << @n
  protected
  def pbump = @n += 10
end
class Quiet
  def bump(by = 1) = by
  def add(l) = l.size
end
t("bump") { Counter.new.bump }
t("bump var") { c = Counter.new; c.bump(3); c.n }
t("up") { c = Counter.new; c.up; c.up; c.n }
t("pub bump") { q = Quiet.new; q.bump(4) }
t("either") { [Quiet.new, Counter.new].map { |o| o.bump(1) } }
t("add") { l = [1]; Counter.new.add(l) }
t("add pub") { l = [1]; Quiet.new.add(l) }
t("fill") { l = [1]; Counter.new.fill(l); l }
t("pbump") { Counter.new.pbump }
t("up_other") { Counter.new.up_other(Counter.new) }
t("public_send bump") { c = Counter.new; c.public_send(:bump) }
t("send bump") { c = Counter.new; c.send(:bump, 5); c.n }
def each_of(xs, &b) = xs.map(&b)
t("symproc arg") { each_of([Counter.new], &:bump) }
t("symproc pub") { each_of([Quiet.new], &:bump) }
module Acc
  attr_accessor :open
  def reads = [shut, (self.shut = 2), shut]
  private
  attr_accessor :shut
  attr_writer :w
  def named = 1
  public
  def later = named
  attr_reader :r1, :r2
  private :r2
end
class UsesAcc; include Acc; def initialize; @shut = 1; @r1 = 5; @r2 = 6; end; end
u = UsesAcc.new
t("open") { u.open = 4; u.open }
t("reads") { u.reads }
t("shut") { u.shut }
t("shut=") { u.shut = 1 }
t("w=") { u.w = 1 }
t("later") { u.later }
t("named") { u.named }
t("r1") { u.r1 }
t("r2") { u.r2 }
class Orig
  def a = 1
  private :a
  alias b a
  public :b
  private def c = 2
  alias_method :d, :c
  def e = 3
  private :e
  def e = 4
  attr_accessor :half
  private :half=
  def set = (self.half = 7; half)
  private(define_method(:dm) { 9 })
  def op_w = (self.half ||= 3; self.half)
end
o = Orig.new
%w[a].each { t("a") { o.a } }
t("b") { o.b }
t("d") { o.d }
t("e") { o.e }
t("half") { o.half }
t("half=") { o.half = 1 }
t("set") { o.set }
t("dm") { o.dm }
t("half ||=") { o.half ||= 5 }
t("half +=") { Orig.new.half += 5 }
class Single
  private_class_method :new
  def self.instance = new
  def self.other = self.new
end
class SubSingle < Single; public_class_method :new; end
t("new") { Single.new }
t("instance") { Single.instance.class }
t("other") { Single.other.class }
t("sub new") { SubSingle.new.class }
k = Single
t("var new") { k.new }
S = Struct.new(:x) do
  def pub = hid + x
  private
  def hid = 10
end
t("struct") { S.new(1).pub }
t("struct hid") { S.new(1).hid }
class Vec
  attr_reader :v
  def initialize(v) = @v = v
  def ==(o) = o.is_a?(Vec) && state == o.state
  def [](i) = v[i]
  def dig2(o) = o.state2
  protected def state = [v]
  private def []=(i, x); v[i] = x; end
  private def <<(x) = 1
  private def state2 = 1
end
t("==") { [Vec.new(1) == Vec.new(1), Vec.new(1) == Vec.new(2)] }
t("state") { Vec.new(1).state }
t("[]=") { w = Vec.new([1]); w[0] = 2 }
t("<<") { w = Vec.new([1]); w << 2 }
class Kid < Vec; protected def state = [v]; end
t("kid ==") { [Vec.new(1) == Kid.new(1), Kid.new(1) == Vec.new(1)] }
class Ghost
  def method_missing(n, *a, **k, &b) = [n, a, k, b&.call]
  def respond_to_missing?(*) = true
  private def boo(x) = x
  private def grow = @g = 1
  private def val=(x); @v = x; end
end
g = Ghost.new
t("g boo") { g.boo(1, k: 2) { 3 } }
t("g grow") { g.grow }
t("g val=") { g.val = 5 }
t("other class") { S.new(1).respond_to?(:hid) }
class PS < Struct.new(:x)
  def pub = hid
  private
  def hid = x
end
t("ps") { [PS.new(1).pub, PS.new(3).x] }
t("ps hid") { PS.new(1).hid }
P2 = Data.define(:x) do
  def pub = hid
  private def hid = x
end
t("data") { P2.new(x: 1).pub }
t("data hid") { P2.new(x: 1).hid }
class Stopper
  def each_n(x) = (@l = x; yield x; yield x + 1; :end)
end
class Stopped
  def go(s) = s.each_n(1) { |x| break x * 10 }
  private def each_n(x) = yield(x)
end
t("break") { Stopped.new.go(Stopper.new) }
t("no break") { r = []; s = Stopper.new; [s.each_n(1) { |x| r << x }, r] }
t("break hid") { Stopped.new.each_n(1) { |x| break x } }
class Conf
  class << self
    def copy_to(o) = o.keep(1)
    protected
    def keep(x) = [name, x]
  end
end
class Conf2 < Conf; end
t("class prot") { Conf.copy_to(Conf2) }
t("class prot out") { Conf2.keep(1) }
module CM
  def pass(o) = [o].map { |k| k.held }
  protected def held = 3
end
class X1; extend CM; end
class X2; extend CM; end
t("extended") { X1.pass(X2) }
t("extended out") { X1.held }
