# String#% and format, scanned as bytes: flags, width, precision, literal %,
# a % that starts no spec, and specs next to multibyte text
p "Views: %.1fms" % 1.25
p "Views: %.1fms" % 1.35
p "ActiveRecord: %.1fms (%d %s, %d cached)" % [0.0, 1, "query", 0]
p "%05.2f|%-6s|%6s|%+d|% d|%x|%X|%o|%b|%e|%g|%c|%%" % [3.14159, "ab", "cd", 5, 7, 255, 255, 8, 5, 12345.678, 0.0001234, 65]
p "%.3s|%10.4f|%-10d|" % ["abcdef", 2.5, 42]
p "%.f|%.e" % [2.5, 12345.0]
p "100%% sure, % s" % "yes"
["%z %s", "%s %s", "%5%", "50%"].each do |f|
  f % "x"
rescue ArgumentError => e
  p e.message
end
p "ünï %s cödé %5s|" % ["ä", "ö"]
p format("%s-%s", "a", :b)
p format("%p %p", nil, "q")
p format("%08.3f", -3.14159)
p format("%.0f %.0f %.0f", 0.5, 1.5, 2.5)
p format("%3d|%-3d|%03d", 7, 7, 7)
p format("%{a} and %<b>05.1f", a: "x", b: 2.25)
p format("%-5{a}|", a: "y")
p "%s" % [[1, 2]]
p "no specs" % []
