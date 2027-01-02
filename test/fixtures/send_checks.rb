# `x.send(:name)` compiled as the call it names still turns away the other calls of a private method
class Calc
  def go(other) = send(:calc, other.calc(1))
  def block(other) = send(:with) { other.with { 5 } }
  def fine = send(:calc, send(:calc, 1))
  def self.raw = :raw
  private_class_method :raw
  private
    def calc(x) = x + 1
    def with = yield
end
p((Calc.new.go(Calc.new) rescue "turned away"))
p((Calc.new.block(Calc.new) rescue "turned away"))
p Calc.new.fine, Calc.send(:raw)
p((Calc.send(:raw, Calc.raw) rescue "turned away"))

class Asked
  def method_missing(name, *args) = [:missing, name, args]
  def respond_to_missing?(*) = true
  private def hid(*args) = [:hid, args]
end
a = Asked.new
p a.send(:hid, a.hid(2)), a.hid(1), a.send(:hid, 3)

module Helpers
  private def helped(x = 0) = [:helped, x]
end
class Object
  include Helpers
end
p String.send(:helped, 1), "x".send(:helped)

# a `__send__` of its own
class Own
  def __send__(*) = :custom
  def value = :value
end
p Own.new.__send__(:value)
