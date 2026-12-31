class A; end
class << A
  def x = 1
end
p A.x
module M; end
class M::A; end
class << M::A
  def x = y
  private
  def y = 2
end
p M::A.x
module Mime; end
class Mime::Types
  class << self
    attr_accessor :log
  end
  self.log = "l"
end
class << Mime::Types
  def dep(o = {}, &block)
    msg = o[:m]
    if !logged?(msg, o[:once])
      block&.call
    end
    msg
  end
  private
  def logged?(m, once)
    @seen = {} unless defined?(@seen)
    r = @seen.key?(m)
    @seen[m] = true if once
    r
  end
end
class Mime::Types
  def self.z = dep(m: "x", once: true)
end
p Mime::Types.log, Mime::Types.z
2.times { Mime::Types.dep(m: "y", once: true) { puts "warned" } }
class A; end
class << A
  attr_accessor :b
  def x = 1
end
A.b = 3
p A.x, A.b
class A
 def self.y = x
end
p A.y