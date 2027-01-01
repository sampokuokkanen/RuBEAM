class Conn
  def self.take
    puts "take"
    new
  end
  def info = "abc"
  def fail! = raise("no")
  def none = nil
end
p defined?(Conn.take.info.size)
p defined?(Conn.take.info.size.nope)
p defined?(Conn.take.nope.size)
p defined?(Conn.take.fail!.size)
p defined?(Conn.take.none.size)
p defined?(Nope.take.info)
conn = Conn.take
p defined?(conn.info.size.to_s), defined?(conn.info.upcase(1, 2, 3).size)
p defined?([3, 1].sort.first.zero?)
