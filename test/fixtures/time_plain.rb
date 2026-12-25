# Times read from the form a database holds, and written in it
def t(*args, **opts)
  x = Time.new(*args, **opts)
  p [x.year, x.month, x.day, x.hour, x.min, x.sec, x.nsec, x.utc?, x.utc_offset]
rescue ArgumentError => e
  puts "#{args.inspect}: #{e.message}"
end
t "2026-01-02 03:04:05", in: "UTC"
t "2026-01-02T03:04:05.123456", in: "UTC"
t "2026-01-02 03:04:05.1", in: "+09:00"
t "2026-01-02 03:04:05.123456789987", in: "UTC"
t "2026-01-02 03:04:05.123456789", in: "UTC", precision: 3
t "2024-02-29 23:59:59.999999999", in: "-03:30"
t "1969-12-31 23:59:59.5", in: "UTC"
t "1900-01-01 00:00:00", in: "UTC"
t "0001-01-01 00:00:00", in: "UTC"
t "2026-01-02 24:00:00", in: "UTC"
t "2026-01-02 03:04:05 +02:00", in: "UTC"
t "2026-01-02 03:04:05.5 UTC"
t "2026-01-02 03:04:05Z", in: "+09:00"
t "2026-13-02 03:04:05", in: "UTC"
t "2026-01-32 03:04:05", in: "UTC"
t "2026-01-02 25:04:05", in: "UTC"
t "2026-01-02 03:60:05", in: "UTC"
t "2026-01-02 03:04:61", in: "UTC"
t "2026-01-02 03:04:05.12x", in: "UTC"
t "2026-01-02 03:04", in: "UTC"
t "12026-01-02 03:04:05", in: "UTC"
x = Time.new("2026-07-08 09:10:11.5")
p x == Time.local(2026, 7, 8, 9, 10, 11.5), x.utc?, x.utc_offset == Time.local(2026, 7, 8).utc_offset

F = "%Y-%m-%d %H:%M:%S"
[Time.utc(2026, 1, 2, 3, 4, 5), Time.utc(999, 12, 31, 23, 59, 59), Time.utc(12026, 1, 1), Time.utc(1970), Time.utc(1969, 12, 31, 23, 59, 59.5),
 Time.new(2026, 1, 1, 0, 0, 0, "+09:00"), Time.new(2026, 1, 1, 0, 0, 0, "-03:30"), Time.at(1_700_000_000.75).utc].each do |x|
  puts x.strftime(F), x.strftime("#{F}.%6N %z"), x.inspect
end
class Stamp < Time
  def label = "stamp #{year}"
end
puts Stamp.utc(2026).label, Stamp.at(0).utc.label, Stamp.now.class, Stamp.new("2026-01-02 03:04:05", in: "UTC").label
p [0.3, 1.1, -0.5, -1.25, 1_700_000_000.1].map { |f| x = Time.at(f); [x.to_i, x.nsec] }
p Time.utc(2026, 1, 2, nil, nil, nil, 0), Time.utc(2026, nil, nil), Time.gm(2026, 3, 4, 5, nil, 6, nil), Time.utc(2026, 1, 2, 3, 4, 5, 6.5)
