require "tempfile"
require "tmpdir"

f = Tempfile.new(["up-", ".txt"])
path = f.path
p File.basename(path).start_with?("up-"), File.extname(path), File.exist?(path)
f.write("one\n", "two\n")
f << "three"
f.flush
p f.size
f.rewind
p f.gets, f.read, f.eof?
f.close
p f.closed?, File.read(path)
f.unlink
p f.path, File.exist?(path)

kept = nil
p Tempfile.create("x") { |t| kept = t.path; t.write("abc"); t.rewind; t.read }
p File.exist?(kept)
p Tempfile.open("y") { |t| t.write("abc") }

def fill(file) = file.write("filled")
g = Tempfile.new
fill(g)
g.rewind
p g.read
g.rewind
buffer = +""
p g.read(4, buffer)
p buffer
g.close!
p g.path

dir = nil
p(Dir.mktmpdir { |d| dir = d; File.write(File.join(d, "a"), "1"); Dir.children(d) })
p File.exist?(dir)
d = Dir.mktmpdir("pre")
p File.basename(d).start_with?("pre"), File.directory?(d)
FileUtils.remove_entry(d)
p Dir.exist?(d)
