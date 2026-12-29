# A number that starts with 0 is octal, as the permissions of files are written
p 0600, 0o600, 010, 0_7, 0_17_7, -017, 00, 0, 0d19, 0D1_0, 0b11, 0x1f
p [0755, 0644], { mode: 0700 }, "%o" % 0644, 0644.to_s(8), 0777 & ~022, 0600 == 384, (01..010).size
p 0.5, 0e1, 10, 100, 0.07, 1.05
def mode(perm = 0640) = perm
p mode, mode(0400)
case 420
when 0644 then puts "rw-r--r--"
end

path = "/tmp/rubeam-octal-#{Process.pid}"
[-> { File.open(path, "w", 0600) { |f| f.write("x") } }, -> { File.write(path, "x", perm: 0640) }, -> { File.open(path, File::RDWR | File::CREAT | File::EXCL, 0400) { |f| f.write("x") } }].each do |x|
  x.call
  p File.stat(path).mode.to_s(8), File.read(path)
  File.chmod(0600, path)
  File.delete(path)
end
