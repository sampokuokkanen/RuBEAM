require "stringio"
class Q
  def self.a(s, l) = b(s, l)
  def self.b(s, l)
    n = 0
    while n < 2
      s.read(1)
      n += 1
    end
    n
  end
  def self.c(s, l)
    if l
      x = [1]
      begin
        return b(s, x)
      ensure
        x << 1
      end
    end
    b(s, l)
  end
end
s = StringIO.new("hello"); Q.b(s, nil); p s.pos
s = StringIO.new("hello"); Q.a(s, nil); p s.pos
s = StringIO.new("hello"); Q.c(s, nil); p s.pos
s = StringIO.new("hello"); Q.c(s, 1); p s.pos
s = StringIO.new("hello"); p Q.c(s, 1); p s.pos
