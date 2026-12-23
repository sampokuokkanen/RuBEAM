# lambdas and procs made in class methods, run on another self that has the
# methods they call too
class Rel
  def where(h) = "rel #{h}"
end

class Base
  def self.where(h) = "base #{h}"
  def self.keep(l) = @l = l
  def self.kept = @l
  def self.att(name) = keep(-> { where(name: name) })
  def self.wrapped(name)
    inner = -> { where(name: name) }
    keep(proc { instance_exec(&inner) })
  end
end

module Att
  def self.included(base) = base.extend(ClassMethods)
  module ClassMethods
    def from_module(name) = keep(-> { where(name: name) })
  end
end

class A < Base
  att :x
end
class B < Base
  include Att
  from_module :y
end
class C < Base
  wrapped :z
end
[A, B, C].each do |c|
  puts Rel.new.instance_exec(&c.kept)
end
puts A.kept.call, B.kept.call
