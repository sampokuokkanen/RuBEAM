# ActiveSupport::TaggedLogging, which a Rails app wraps its logger in at boot.
require "active_support"
require "active_support/logger"
require "active_support/tagged_logging"
require "active_support/broadcast_logger"

plain = ActiveSupport::Logger.new(STDOUT)
log = ActiveSupport::TaggedLogging.new(plain)
log.info("no tag")
log.tagged("web") { log.info("one tag") }
log.tagged("web", "42") { |l| l.info("two tags") }
log.tagged("outer") do
  log.tagged("inner") { log.info("nested") }
  log.info("back")
end
log.tagged("", nil) { log.info("blank tags are left out") }
begin
  log.tagged("lost") { raise "stop" }
rescue => e
  log.info("after #{e.message}")
end
plain.info("the one it was made from")
p plain.respond_to?(:tagged), log.respond_to?(:tagged), log.class

puts "without a block"
jobs = log.tagged("job")
jobs.info("tagged for good")
jobs.tagged("more").info("and more")
jobs.info("still one")
log.info("not this one")
log.tagged("a") { log.tagged("b").info("from inside") }

puts "pushed"
log.push_tags("x", "y")
log.info("pushed")
log.pop_tags
log.info("popped")
log.flush
log.info("flushed")

puts "each thread its own"
log.tagged("main") do
  Thread.new { log.info("thread"); log.tagged("t") { log.info("thread tagged") } }.join
  log.info("main")
end

puts "two loggers"
one = ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new(STDOUT))
two = ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new(STDOUT))
one.tagged("one") { two.info("two"); one.info("one") }

puts "its own formatter, and a broadcast"
class Short < Logger::Formatter
  def call(severity, time, progname, msg) = super.sub(/\[T #\d+\]/, "[T]")
end
stamped = Logger.new(STDOUT)
stamped.formatter = Short.new
stamped = ActiveSupport::TaggedLogging.new(stamped)
stamped.formatter.datetime_format = "T"
stamped.tagged("fmt") { stamped.warn("formatted") } if stamped.formatter.is_a?(ActiveSupport::TaggedLogging::Formatter)
both = ActiveSupport::BroadcastLogger.new(log)
both.tagged("cast") { both.info("broadcast") }
ActiveSupport::TaggedLogging.logger(STDOUT).tagged("made") { |l| l.info("by logger") }
