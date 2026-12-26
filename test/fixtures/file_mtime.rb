# File.mtime is a Time, with nothing else of the program naming one
m = File.mtime(__FILE__)
p m.class, m.year >= 2025, File.mtime(__FILE__) == m, (m <=> File.mtime(__FILE__))
begin
  File.mtime("/no/such/file")
rescue Errno::ENOENT => e
  p e.class
end
