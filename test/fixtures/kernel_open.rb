# open(path) in an object, a class and at the top, with a block that changes a local, and a class's own open
require "tmpdir"
require "pathname"
class Reader
  def all(path) = open(path) { |io| io.read }
  def lines(path)
    n = 0
    open(path, "r:UTF-8") { |io| io.each_line { n += 1 } }
    n
  end
  def handle(path)
    f = open(path)
    f.gets
  ensure
    f&.close
  end
  def self.first(path) = open(path) { |io| io.gets }
end

class Door
  def open(who = "nobody") = "door for #{who}"
  def go = [open, open("ann")]
  def self.open(x) = "class door #{x}"
  def self.go = open(1)
end

# (an `open` that changes its object, and is called without a receiver)
class Tap
  attr_reader :times
  def open = @times = (@times || 0) + 1
  def twice
    open
    open
    self
  end
end

class Gate < Door
  def through = open("gate")
end

Dir.mktmpdir do |dir|
  path = "#{dir}/a.txt"
  open(path, "w") { |f| f << "one\ntwo\n" }
  r = Reader.new
  p r.all(path), r.lines(path), r.handle(path), Reader.first(path)
  p open(path).read, open(path) { |f| f.gets; f.gets }
  p open(Pathname(path)) { |f| f.read(3) }, [path].map(&method(:open)).first.read
  File.open(path, "rb") do |f|
    f.pos = 4
    p f.read(2), f.pos, (f.pos = 1), f.gets
    f.pos = 100
    p f.read(1), f.read
  end
  begin
    r.all("#{dir}/none")
  rescue Errno::ENOENT => e
    puts e.class
  end
end
p Door.new.go, Door.go, Gate.new.through
p Tap.new.twice.times
