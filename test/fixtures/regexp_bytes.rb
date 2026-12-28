require "strscan"

# strings with bytes that aren't UTF-8, by regexps and StringScanner
data = "ab\r\n\xFF\x89\r\nXB".b
p data =~ /XB/, data.index(/\r\n/), data[/\r\n(.+)XB/m, 1].bytesize, data.scan(/\r\n/).size
p data.match(/B/, 3).begin(0), data.sub(/XB/, "q").bytesize, data.gsub(/[\x80-\xFF]/n, "").bytesize

s = StringScanner.new("--XB\r\n".b + (0..255).to_a.pack("C*") + "\r\n--XB--".b)
p s.scan_until(/--XB\r\n/), s.check_until(/\r\n--XB/).bytesize, s.getch.bytesize
p s.scan_until(/(\r\n)?--XB(--)?/m).bytesize, s[2], s.eos?

# positions are in characters: "\r\n" is two, and so is a letter with its accent apart
text = "a\r\nb\r\n\u0065\u0301x"
p text =~ /b/, text =~ /x/, text.match(/x/).begin(0), text.match(/\n(.)/).offset(1), text.index(/b/, 2)
u = StringScanner.new("\r\né!")
p u.getch, u.getch, u.getch, u.charpos, u.pos
