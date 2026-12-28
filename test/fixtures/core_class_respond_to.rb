# respond_to? of a core class, for its own methods: each is called too, so the
# table (MethodTables.own?) lists nothing that RuBEAM doesn't have.
require "tmpdir"

def ask(c, m, *args)
  called = begin
    c.public_send(m, *args)
    true
  rescue NoMethodError
    false
  end
  puts "#{c}.#{m} #{c.respond_to?(m)} #{called}"
end

%i[sqrt cbrt log log2 log10 sin cos tan atan exp].each { |m| ask(Math, m, 0.5) }
ask(Math, :hypot, 3, 4)
ask(Process, :clock_gettime, Process::CLOCK_MONOTONIC)
ask(Process, :pid)

Dir.mktmpdir do |dir|
  a = File.join(dir, "a.txt")
  b = File.join(dir, "b.txt")
  ask(File, :write, a, "x\n")
  ask(File, :binwrite, a, "x\n")
  %i[open read binread readlines exist? file? directory? symlink? readable? writable? size size? zero? empty?
     basename dirname extname split expand_path absolute_path absolute_path? realpath].each { |m| ask(File, m, a) }
  ask(File, :join, "a", "b")
  ask(File, :fnmatch, "*.txt", a)
  ask(File, :fnmatch?, "*.txt", a)
  ask(File, :chmod, 0o644, a)
  ask(File, :rename, a, b)
  ask(File, :delete, b)
  ask(File, :unlink)
  d = File.join(dir, "d")
  ask(Dir, :mkdir, d)
  %i[glob [] exist? entries children each_child foreach rmdir].each { |m| ask(Dir, m, d) }
  %i[pwd getwd].each { |m| ask(Dir, m) }
  Dir.mkdir(d)
  ask(Dir, :delete, d)
  Dir.mkdir(d)
  ask(Dir, :unlink, d)
  ask(IO, :write, a, "x")
  ask(IO, :binwrite, a, "x")
  %i[read binread readlines].each { |m| ask(IO, m, a) }
end

%i[compile escape quote union].each { |m| ask(Regexp, m, "a") }
ask(Encoding, :name_list)
ask(Encoding, :find, "UTF-8")
ask(Encoding, :default_external)
ask(Encoding, :default_internal)
ask(Integer, :sqrt, 9)
ask(Integer, :try_convert, 9)
ask(Array, :[], 1)
ask(Array, :try_convert, 1)
ask(Hash, :[], [[1, 2]])
ask(Hash, :try_convert, 1)
ask(Hash, :ruby2_keywords_hash?, {})
ask(Hash, :ruby2_keywords_hash, {})
ask(String, :try_convert, "a")
ask(Exception, :to_tty?)

# what neither has, what an instance has, and a method of the program's own
[Math, File, Dir, Process, Integer, Hash].each { |c| ask(c, :no_such_method) }
p Integer.respond_to?(:times), Hash.respond_to?(:fetch), String.respond_to?(:upcase), File.respond_to?("read")
class String
  def self.mine = 1
end
p String.respond_to?(:mine), Integer.respond_to?(:mine)
class MyHash < Hash; end
p MyHash.respond_to?(:[]), MyHash.respond_to?(:try_convert)
