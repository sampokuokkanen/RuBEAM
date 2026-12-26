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
p "a\r\n".chomp("\n"), "a\r".chomp("\n"), "a\r\n".chomp("\r"), "a\n".chomp("\r\n")
class Counter
  def up(to, by: 1)
    i = 0
    yield i += by while i < to
  end
end
p Counter.new.to_enum(:up, 6, by: 2).to_a
p String.new(capacity: 5), String.new("a", capacity: 5)
p "héllo".byteindex("l"), "héllo".byteindex("l", 4), "abc".byteindex("c", -1), "abc".byteindex("c", -9)
p "abc".byteindex("", 3), "abc".byteindex("", 4), "héc".byteindex(/c/), "abc".byteindex("abcd")
p "abcabc".byterindex("b"), "abcabc".byterindex("b", 3), "abcabc".byterindex("b", -3), "ab".byterindex("abc"), "aaa".byterindex("aa"), "abc".byterindex("")
begin
  "héllo".byteindex("l", 2)
rescue IndexError => e
  puts e.message
end
