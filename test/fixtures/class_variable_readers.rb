class Sub
  class << self
    def add(x)
      list << x
      list.size
    end
    def list
      @@list ||= []
    end
    def plain = @@plain
    def own = @own ||= []
    def h = @@h ||= {}
  end
  @@plain = [0]
  def add(x) = self.class.list << x
end
class Kid < Sub; end
p Sub.add(1), Kid.add(2), Sub.list
Sub.list << 3
Kid.list.push(4)
p Sub.list
Sub.plain << 1
p Sub.plain
Sub.own << 5
p Sub.own, Kid.own
Sub.h[:a] = 1
p Kid.h
Sub.new.add(9)
p Sub.list
class Reporter
  attr_accessor :list
  def <<(x)
    @n = x
    self
  end
end
Reporter.new << 1
Sub.add(100)
p Sub.list
