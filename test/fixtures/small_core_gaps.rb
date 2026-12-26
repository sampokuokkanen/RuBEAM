# an exception that sets its own backtrace; errors and constants libraries name
class Wrapped < StandardError
  def initialize(m, cause) = (super(m); set_backtrace(cause.backtrace || []))
end
begin
  raise "x"
rescue => e
  w = Wrapped.new("w", e)
  p w.message, w.backtrace.class
end
p Errno::ENETDOWN.new.message, Errno::ESRCH.new("pid 1").message
require "zlib"
p Zlib::MAX_WBITS, Zlib::SYNC_FLUSH
Kernel.warn("to stderr")
if RUBY_PLATFORM == "java"
  require "java"
else
  require "digest"
end
p Digest::MD5.hexdigest("a")
