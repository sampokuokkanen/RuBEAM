module A1
  def self.included(mod)
    mod.extend self
  end
  def bindit = "a"
end
class X1; include A1; puts bindit; end
module A2
  def self.included(mod) = mod.extend(A2)
  def bindit = "b"
end
class X2; include A2; puts bindit; end
module A3
  def self.included(mod)
    mod.send(:extend, self)
  end
  def bindit = "c"
end
class X3; include A3; puts bindit; end
module A4
  class << self
    def included(mod)
      super
      mod.extend self
    end
  end
  def bindit = "d"
end
class X4; include A4; end
puts X4.bindit, X4.new.bindit
class X5 < X4; end
puts X5.bindit
module A5; extend self; def self.included(m); m.extend self; end; def bindit = "e"; end
class X6; include A5; end
puts X6.bindit, A5.bindit
