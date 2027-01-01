# DateTime.rfc2822 and httpdate.
require "date"
require "time"
p DateTime.rfc2822("Mon, 01 Jan 2024 10:00:00 +0900"), DateTime.rfc822("Sat, 3 Feb 2001 00:00:00 +0000").to_time.utc
p DateTime.httpdate("Sat, 03 Feb 2001 01:02:03 GMT")
["5", "", "Sat, 99 Feb 2001 00:00:00 +0000", nil].each do |s|
  p DateTime.rfc2822(s)
rescue ArgumentError, TypeError => e
  p [s, e.class, e.message]
end
begin; DateTime.httpdate("x"); rescue => e; p e.class, e.message; end
begin; DateTime.rfc2822("Fri, 30 Feb 2001 00:00:00 +0000"); rescue => e; p e.class; end
begin; p Time.rfc2822("Sat, 99 Feb 2001 00:00:00 +0000"); rescue => e; p e.class; end
begin; p Time.rfc2822("Fri, 30 Feb 2001 00:00:00 +0000").utc; rescue => e; p e.class; end
