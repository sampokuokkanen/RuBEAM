# The one instance of a Singleton keeps what it is given
require "singleton"
class Conf
  include Singleton
  attr_accessor :a, :list
  def initialize = (puts "made"; @a = 1; @list = [])
  def add(x) = (@list << x; self)
end
Conf.instance.a = 2
p Conf.instance.a, Conf.instance.equal?(Conf.instance)
Conf.instance.list << 1 << 2
Conf.instance.add(3)
p Conf.instance.list, Thread.new { Conf.instance.a }.value
class Sub < Conf; end
p Sub.instance.class, Sub.instance.a, Conf.instance.a
begin; Conf.new; rescue NoMethodError => e; puts e.message; end
begin; Conf.instance.dup; rescue TypeError => e; puts e.message; end
begin; Conf.instance.clone; rescue TypeError => e; puts e.message; end
