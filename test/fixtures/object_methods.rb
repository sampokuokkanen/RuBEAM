# a method the program gives Object or Kernel, called on an object whose class
# has a core superclass, and on an enumerator
class Object
  def zork(m = 1) = [self.class, m]
  def message = "Object's"
end
module Kernel
  def zark = 7
end
class MS < String; end
class MA < Array; end
class MN < Numeric; end
class ME < StandardError
  def twice = [zork(2), zark]
end
class MF < ME; end
def id(x) = x
[MS.new("a"), MA[1], MN.new, ME.new("own"), MF.new("own")].each do |x|
  p id(x).zork(3), id(x).zark, x.message
end
p ME.new.twice, MF.new.twice
begin
  raise MF, "raised"
rescue => e
  p e.zork, e.message
end
p({ a: 1 }.each.zark, [1].each.zark, [1].is_a?(Enumerator))
# (Array's and String's methods give plain ones)
x = MA[3, 2]
p x.sort.class, x.compact.class, x.dup.class, x.each { }.class, x.push(1).class
s = MS.new("ab")
p s.upcase.class, s.strip.class, s.dup.class, (s << "c").class
p 0 ** -1.0, "abc".gsub(/[bc]/, Hash.new("z"))
begin; 0 ** -1; rescue => e; p e.class; end
p 0.0 ** -1, 0 ** 0, 0 ** 2
