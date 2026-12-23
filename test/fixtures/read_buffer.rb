require "stringio"
def sum(io)
  buf = +""
  out = []
  while io.read(3, buf)
    out << buf.dup
  end
  p buf
  io.rewind
  out
end
p sum(StringIO.new("abcdefgh"))
File.write("/tmp/corundum_read_buffer", "abcdefgh")
f = File.open("/tmp/corundum_read_buffer")
p sum(f)
b = +"zz"
p f.read(2, b)
p b
p f.read
p f.read(1, b)
p b
s = StringIO.new("hello")
p s.read, s.read(1), s.read(0)
s.rewind
p s.readpartial(2, b)
p b
File.delete("/tmp/corundum_read_buffer")
