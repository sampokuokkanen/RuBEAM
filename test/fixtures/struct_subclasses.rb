# Subclasses of Struct, structs under them, and what a class of one includes.

module Far
  class Options < Struct
    def self.from(value) = value ? new.update(value) : new
    def self.kinds = @kinds ||= {}
    def update(obj)
      obj.each { |k, v| send(:"#{k}=", v) }
      self
    end
    def keys = members.reject { |m| send(m).nil? }
    def [](key)
      key == :magic ? 42 : super
    end
    def each
      return to_enum(:each) unless block_given?
      members.each { |k| yield(k, send(k)) }
    end
    def inspect = "#<#{self.class} #{keys.inspect}>"
  end
  Req = Options.new(:url, :body) do
    def loud = url.upcase
  end
  class Retry < Far::Options.new(:max, :interval)
    LIMIT = 3
    def self.from(v) = v.is_a?(Integer) ? new(v) : super(v)
    def max = (self[:max] ||= 2).to_i
    def interval
      (self[:interval] ||= 0).to_f
    end
  end
end
r = Far::Req.new("a", 2)
p r, r.loud, r[:url], r[0], r["body"], r[:magic], r.to_a, r.to_h, r.size, r == Far::Req.new("a", 2), r.members, Far::Req.members
p Far::Req.superclass, Far::Req.from({ url: "z" }), Far::Req.from(nil)
x = Far::Retry.from(5)
p x.max, x.interval, x.keys, Far::Retry.from({ interval: 3 }).interval, Far::Retry.new.max, Far::Retry::LIMIT
x[:max] = 9
x.interval = 4
p x.max, x.to_h, x.each.to_a
begin; r[:nope]; rescue NameError => e; p e.message; end
begin; r[7]; rescue IndexError => e; p e.message; end
p r.map { |k, v| [k, v] }, r.is_a?(Far::Options), r.values, r.dig(:url)

class Plain < Struct
  def total = to_a.sum
end
Pt = Plain.new(:x, :y)
a = Pt.new(1, 2)
p a, a.total, a.each_pair.to_a, a.values_at(0, 1), a.hash == Pt.new(1, 2).hash, a.sort, a.sum
case a
in [x, y] then p [x, y]
end
case a
in {x:} then p x
end
a.x = 5
p a.x, a.to_s
module Q
  require "json"
  J = JSON.generate([1])
end
p Q::J

module Aws
  module Structure
    def initialize(values = {})
      values.each { |k, v| self[k] = v }
    end
    def empty? = to_h.empty?
  end
  class EmptyStructure < Struct.new('AwsEmptyStructure')
    include(Aws::Structure)
  end
  class Req < Struct.new(:a, :b)
    include Aws::Structure
  end
end
e = Aws::EmptyStructure.new
p e.empty?, e.to_a, e.to_h, e.members, Aws::EmptyStructure.members, e == Aws::EmptyStructure.new
p Aws::EmptyStructure.name
begin; e[:x]; rescue => x; p x.class, x.message; end
begin; e.x; rescue NoMethodError => x; puts x.message[0, 40]; end
r = Aws::Req.new(a: 1)
p r.a, r.b, r.empty?

module Loud
  def to_s = "loud #{super}"
  def total = values.sum
end
class Pt1x < Struct.new(:x, :y)
  include Loud
  include Comparable
  def <=>(o) = x <=> o.x
  def y = super * 10
end
a = Pt1x.new(1, 2)
b = Pt1x.new(3, 4)
p a, a.to_s, a.total, a < b, [b, a].min, a.y, a == Pt1x.new(1, 2), a.to_a, a[:y], Pt1x.members
a.x = 9
p a.x, a.to_h
h = { a => 1 }
p h[Pt1x.new(9, 2)]
class Kw < Struct.new(:q, :w, keyword_init: true)
  include Loud
end
p Kw.new(q: 1).to_h, Kw.new(q: 1, w: 2).total

KEYS = %i[type text ts].freeze
class Re
  TOK = %i[
    a
    b
  ].freeze
  Token = Struct.new(*TOK) do
    attr_accessor :previous
    def offset = [a, b]
  end
  Opt = Struct.new(*TOK, :c) do
    def self.for(**o) = new(*o.values_at(*TOK), 9)
  end
end
t = Re::Token.new(1, 2)
t.previous = 5
p t, t.offset, t.previous, Re::Opt.for(a: 1, b: 2)

module Guide; end
Guide::Credit = Data.define(:name, :url) do
  def self.from(h) = new(name: h[:n], url: clean(h[:u]))
  def self.clean(v) = v&.strip
  def ok? = !name.nil?
end
c = Guide::Credit.from({ n: "x", u: " y " })
p c, c.ok?, Guide::Credit.name
Guide::Pt = Struct.new(:x) do
  def twice = x * 2
end
p Guide::Pt.new(4).twice
