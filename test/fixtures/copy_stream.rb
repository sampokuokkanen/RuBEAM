require "stringio"
require "pathname"
dir = "/tmp/corundum_copy_stream_#{Process.pid}"
Dir.mkdir(dir)
path = File.join(dir, "a.txt")
io = StringIO.new("hello, world")
p IO.copy_stream(io, path), File.read(path), io.pos, io.read(1)
out = StringIO.new
p IO.copy_stream(path, out), out.string
out = StringIO.new
p IO.copy_stream(path, out, 5), out.string
File.open(path, "rb") { |f| p IO.copy_stream(f, File.join(dir, "b.txt"), 4, 7) }
p File.read(File.join(dir, "b.txt"))
big = "x" * 3_000_000
p IO.copy_stream(StringIO.new(big), path), File.size(path)
p IO.copy_stream(Pathname.new(path), Pathname.new(File.join(dir, "b.txt")))
begin
  IO.copy_stream("/nonexistent/x", path)
rescue SystemCallError => e
  p e.class
end
%w[a.txt b.txt].each { |f| File.delete(File.join(dir, f)) }
Dir.rmdir(dir)
