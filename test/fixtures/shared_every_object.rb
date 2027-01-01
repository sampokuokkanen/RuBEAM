# Every object of a class with a lock that the class keeps one of is shared, wherever it's made
class Cache
  def self.default = @default ||= new(Cache.new(nil))
  def self.tapped = @tapped ||= new(nil).tap { |c| c.put(:tap) }
  def initialize(up)
    @lock = Mutex.new
    @up = up
    @h = {}
  end
  def put(k) = @lock.synchronize { @h[k] = 1 }
  def keys = @h.keys
  def up = @up
end
Cache.default.put(:a)
Thread.new { Cache.default.put(:b); Cache.default.up.put(:c) }.join
p Cache.default.keys, Cache.default.up.keys, Thread.new { Cache.tapped.keys }.value

# an ordinary one given to a thread
mine = Cache.new(nil)
mine.put(:x)
Thread.new { mine.put(:y) }.join
p mine.keys

# a subclass that inherits the method has its own
class Sub < Cache
  def initialize(up)
    super
    put(:sub)
  end
end
Sub.default.put(:d)
Thread.new { Sub.default.put(:e) }.join
p Sub.default.keys, Sub.default.class, Cache.default.keys

# two whose making asks for the other, from a thread of its own
class Two
  def self.current(d = 0) = @current ||= new(d)
  def initialize(d)
    @lock = Mutex.new
    @v = d == 0 ? Thread.new { Two.current(1).v }.value + 1 : 1
  end
  def v = @v
end
p [1, 2].include?(Two.current.v)
