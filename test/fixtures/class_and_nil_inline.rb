# `self.class`, `x.nil?` and a class method's call of another that subclasses
# override, compiled without a dispatch through the runtime
class Promise
  def class = "promise!"
  def nil? = :maybe
end

class Foo
  def k = self.class
  def n(x) = x.nil?
  def c(x) = x.class
end
class Bar < Foo; end

f = Foo.new
p f.k, Bar.new.k
p [nil, 1, "s", :s, [], {}, 1.5, true, false, f, Promise.new].map { |x| f.n(x) }
p [nil, 1, "s", :s, [], {}, 1.5, true, f, Promise.new, Foo, Comparable].map { |x| f.c(x) }

class Later; end
Later.define_method(:nil?) { :later }
p f.n(Later.new)

class Base
  def self.logger = @logger || default_logger
  def self.default_logger = :base
  def self.tag(x, &b) = [default_tag(x), b ? b.call : nil]
  def self.default_tag(x) = "b#{x}"
  def self.set(l) = (@logger = l)
end
class A < Base
  def self.default_logger = :a
  def self.default_tag(x) = "a#{x}"
end
class B < A; end
class C < Base; end
D = Class.new(Base) { def self.default_logger = :d }
p [Base.logger, A.logger, B.logger, C.logger, D.logger]
p [Base.tag(1) { 2 }, B.tag(3), D.tag(4)]
B.set(:own)
p [B.logger, A.logger]
