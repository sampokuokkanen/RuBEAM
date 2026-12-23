# Logger on files and streams: header, appending, rotation by size and by
# period, reopening, writes from other threads (a request is one), Rails' loggers.
require "logger"
require "fileutils"
require "active_support"
require "active_support/logger"
require "active_support/broadcast_logger"

DIR = File.join("/tmp", "corundum_logger_#{Process.pid}")
FileUtils.mkdir_p(DIR)
def path(name) = File.join(DIR, name)
def show(name) = File.read(path(name)).gsub(/\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(\.\d+)?( [+-]\d{4})?/, "T").gsub(/#\d+\]/, "#pid]")
def files = Dir.children(DIR).sort
def plain(log)
  log.formatter = ->(_, _, _, m) { "#{m}\n" }
  log
end

log = Logger.new(path("a.log"))
log.info("first")
log.warn("日本 é")
puts show("a.log")
Thread.new { log.info("from a thread") }.join
log.close
log = Logger.new(path("a.log"))
log.error("appended")
puts show("a.log")

puts "streams"
out = Logger.new(STDOUT)
out.formatter = ->(severity, _, _, m) { "#{severity} #{m}\n" }
out.info("to stdout é")
plain(Logger.new($stdout)).info("to $stdout")
Logger.new(File::NULL).info("nowhere")
Logger.new(nil).info("nowhere")
p STDOUT.path, STDOUT.respond_to?(:write), STDOUT.respond_to?(:nope)

puts "by size"
log = plain(Logger.new(path("s.log"), 3, 100, skip_header: true))
12.times { |i| log.info("#{i} " + "x" * 40) }
files.grep(/s\.log/).each { |f| puts f, show(f) }

puts "rotated in a thread, seen by all"
log = plain(Logger.new(path("t.log"), 2, 50))
log.info("y" * 60)
Thread.new { log.info("in the thread") }.join
log.info("after it")
files.grep(/t\.log/).each { |f| puts f, show(f) }

puts "by period"
File.write(path("d.log"), "old\n")
log = plain(Logger.new(path("d.log"), "everytime", shift_period_suffix: "S"))
log.info("one")
log.info("two")
files.grep(/d\.log/).each { |f| puts f, show(f) }
log = plain(Logger.new(path("e.log"), "daily", skip_header: true))
log.info("today")
log.info("today too")
files.grep(/e\.log/).each { |f| puts f, show(f) }

puts "reopened"
log = plain(Logger.new(path("r.log"), skip_header: true))
log.info("before")
File.rename(path("r.log"), path("r.old"))
log.reopen
log.info("after")
puts show("r.old"), show("r.log")

puts "a File given"
f = File.open(path("f.log"), "a")
f.binmode
f.sync = true
log = ActiveSupport::Logger.new(f)
log.info("é through a File")
Thread.new { log.info("and in a thread") }.join
puts show("f.log")
p ActiveSupport::Logger.logger_outputs_to?(log, path("f.log")), ActiveSupport::Logger.logger_outputs_to?(log, STDOUT)
p ActiveSupport::Logger.logger_outputs_to?(ActiveSupport::Logger.new(STDOUT), STDERR, STDOUT)

puts "broadcast"
both = ActiveSupport::BroadcastLogger.new(ActiveSupport::Logger.new(path("g.log"), skip_header: true), ActiveSupport::Logger.new(STDOUT))
both.info("to both")
puts show("g.log")

begin
  Logger.new(path("no/such/dir.log"))
rescue Errno::ENOENT => e
  puts e.message.sub(DIR, "DIR")
end

puts "flags"
begin
  File.open(path("new"), File::WRONLY)
rescue Errno::ENOENT
  puts "not there"
end
File.open(path("new"), File::WRONLY | File::CREAT | File::EXCL) { |x| x.write("abc") }
begin
  File.open(path("new"), File::WRONLY | File::CREAT | File::EXCL)
rescue Errno::EEXIST
  puts "there"
end
File.open(path("new"), File::WRONLY | File::APPEND) { |x| x.puts("dé") }
puts File.read(path("new"))

puts "directories"
FileUtils.mkdir_p(path("x/y/z"))
File.write(path("x/y/z/f"), "kept elsewhere")
FileUtils.mv(path("x/y/z/f"), path("x"))
p Dir.children(path("x")).sort
begin
  Dir.mkdir(path("x"))
rescue Errno::EEXIST => e
  puts e.message.sub(DIR, "DIR")
end
FileUtils.rm_rf(DIR)
p File.exist?(DIR)
