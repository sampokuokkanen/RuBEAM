# respond_to? of a class or module, whose answer is kept until a method is defined
module Tools
  def self.a = 1
  def self.hidden = 2
  private_class_method :hidden
end
class Base
  class << self
    attr_accessor :setting
    def shared = 1
    private def inner = 1
  end
end
class Sub < Base; end
class Asks
  def self.respond_to?(m, all = false) = m == :only || super
end
class Missing
  def self.respond_to_missing?(m, all = false) = m.to_s.start_with?("dyn_") || super
  def self.method_missing(m, *) = m
end
def show(c) = p([c.respond_to?(:a), c.respond_to?(:hidden), c.respond_to?(:setting), c.respond_to?(:setting=), c.respond_to?(:shared), c.respond_to?(:inner),
                 c.respond_to?(:hidden, true), c.respond_to?(:late), c.respond_to?(:new), c.respond_to?(:name), c.respond_to?(:only), c.respond_to?(:dyn_x)])
2.times { [Tools, Base, Sub, Asks, Missing, String, Comparable, Math].each { |c| show(c) } }
p Sub.respond_to?("shared")
# defined later: seen at once
Base.define_singleton_method(:late) { 1 }
show(Base)
show(Sub)
show(Tools)
Tools.define_singleton_method(:dyn_x) { 1 }
show(Tools)
Thread.new { show(Tools) }.join
