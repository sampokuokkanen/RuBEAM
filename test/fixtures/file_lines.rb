# File's class methods that read lines or a part: their options count
require "tmpdir"
PATH = File.join(Dir.tmpdir, "rubeam_file_lines_#{Process.pid}")
File.write(PATH, "one\ntwo\r\n\nfour;five")

p File.readlines(PATH), File.readlines(PATH, chomp: true), File.readlines(PATH, ";"), File.readlines(PATH, ";", chomp: true)
p File.readlines(PATH, encoding: "UTF-8"), IO.readlines(PATH, chomp: true), File.readlines(PATH, "")
p File.read(PATH, 5), File.read(PATH, 3, 4), File.read(PATH, 5, 100), File.read(PATH, 0, 100), File.read(PATH, nil, 14), File.read(PATH, mode: "rb").size
p File.binread(PATH, 3), IO.binread(PATH, 4, 2)

p(File.foreach(PATH) { |line| p line })
File.foreach(PATH, chomp: true) { |line| p line }
File.foreach(PATH, ";") { |line| p line }
p File.foreach(PATH).with_index.map { |line, i| [i, line.size] }, File.foreach(PATH, chomp: true).to_a, File.foreach(PATH).first
p IO.foreach(PATH).count, File.foreach(PATH).lazy.map(&:strip).reject(&:empty?).first(2)
begin
  File.foreach(PATH + ".none") { |line| p line }
rescue Errno::ENOENT => e
  puts e.message.sub(PATH, "PATH")
end
File.delete(PATH)
File.write(PATH, "a
b



c
")
p File.readlines(PATH, "", chomp: true), File.readlines(PATH, "")
