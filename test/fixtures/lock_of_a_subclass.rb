# A lock that a subclass of a class kept by its class makes
class Cache
  def self.default = @default ||= new
  def initialize = (@lock = Mutex.new; @n = 0)
  def add = @lock.synchronize { n = @n; sleep 0.001; @n = n + 1 }
  def n = @n
end
class Sub < Cache
  def initialize = (@lock = Mutex.new; @n = 0)
end
Cache.default.add
s = Sub.new
20.times.map { Thread.new { s.add } }.each(&:join)
p s.n
