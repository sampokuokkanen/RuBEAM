# methods made and removed at run time; clamp; write-back when only an
# unrelated class has a writer of the reader's name
class G
  def self.mod = @mod ||= Module.new.tap { |m| include m }
  def self.gen(n)
    mod.module_eval("def #{n} = :#{n}")
  end
  def self.clear
    @mod&.module_eval { undef_method(*instance_methods) }
  end
end
G.gen("a"); G.gen("b")
p G.new.a, G.new.respond_to?(:b), G.mod.instance_methods.sort
G.clear
p G.new.respond_to?(:a), G.mod.instance_methods
G.gen("b")
p G.new.b

p 5.clamp(1, 3), 2.5.clamp(1..2), 0.clamp(1..), "b".clamp("c", "d")

class Unrelated; attr_accessor :cache; end
class Cache
  def initialize = @h = { "a" => 1 }
  def drop!(n) = @h.delete(n)
end
class Conn
  def cache = Cache.new
  def create(n) = cache.drop!(n)
end
p Conn.new.create("a")
def outside(c) = c.cache.drop!("a")
p outside(Conn.new)
