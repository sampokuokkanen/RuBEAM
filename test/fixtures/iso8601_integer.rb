# Time#iso8601, Time.at a Rational, UUIDs, and Integer() of a string
require "time"
require "securerandom"
[Time.at(1_700_000_000, 123_456_789, :nsec), Time.at(Rational(-11, 2)), Time.at(0), Time.at(1.25), Time.utc(12026, 1, 2, 3, 4, 5)].each do |t|
  [0, 1, 3, 6, 9].each { |d| puts t.utc.iso8601(d), t.getlocal("+05:30").iso8601(d), t.getlocal("-03:00").xmlschema(d) }
end
ids = Array.new(500) { SecureRandom.uuid }
p ids.uniq.size, ids.all? { |i| i.match?(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/) }, ids.map { |i| i[19] }.uniq.sort
r = Rational(-11, 2)
p r, (r * 1_000_000_000).round, r.floor
t = Time.at(r)
p t.nsec, t.utc.to_s
%w[0 1 -1 +5 007 08 12_3 1__2 _1 0x1f -0b11 0o17 999999999999999999 1234567890123456789012 -999999999999999999 1a a - --1 1.5].push("", " 12 ", "-0", "\n7\n", "1 2").each do |s|
  puts "#{s.inspect} #{Integer(s, exception: false).inspect} #{Integer(s, 10, exception: false).inspect} #{Integer(s, 16, exception: false).inspect} #{s.to_i} #{s.to_i(10)} #{s.to_i(16)}"
end
[37, 1].each { |base| begin; p Integer("0", base); rescue ArgumentError => e; puts e.class; end }
p Integer("0", 16), Integer("0", 2)
