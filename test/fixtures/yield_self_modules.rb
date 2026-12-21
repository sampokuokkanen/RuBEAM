class Stk
  def initialize(*args)
    @list = []
    yield(self) if block_given?
  end
  def use(x) = @list << x
  def size = @list.size
end
p Stk.new { |m| m.use 1; m.use 2 }.size
module A; def a = 1; end
module B; end
module B; include A; end
p B.ancestors, B.include?(A)
B.include(A)
p :ok
def inner
  Thread.each_caller_location { |l| return "#{File.basename(l.path)}:#{l.lineno}" }
end
def outer = inner
p outer.start_with?("t97.rb:")
class K
  def app
    @app ||= begin
      @x = 1
      :a
    end
  end
  def x = @x
end
k = K.new
k.app
p k.x
class L
  def app
    @app || (@app = begin
      @x = 2
      :a
    end)
  end
  def x = @x
end
l = L.new
l.app
p l.x
class M
  def app
    @app ||= begin
      @x = 3
      :a
    end
    nil
  end
  def x = @x
end
m = M.new
m.app
p m.x
require "monitor"
class Cfg101
  attr_accessor :middleware
  def initialize = @middleware = :proxy
end
class R101
  def config = (@config ||= Cfg101.new)
end
class E101 < R101
  def initialize = @lock = Monitor.new
  def config = (@config ||= Cfg101.new)
  def app
    @app || @lock.synchronize {
      @app ||= begin
        config.middleware = :built
        :app
      end
    }
  end
end
class A101 < E101
  def config = (@config ||= Cfg101.new)
end
a101 = A101.new
a101.app
p a101.config.middleware
