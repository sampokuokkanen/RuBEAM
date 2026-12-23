# regexps on strings that aren't UTF-8: each byte is a character
b = "\x89PNG\n\x1A\xFFx9".b
p b.match?(/\x89PNG/n), b.match?(/\A\x89/n), b =~ /PNG/, b[/[a-z]/], b.match?(/zzz/)
m = b.match(/(P)(N)(q)?/)
p m.begin(0), m.pre_match.bytesize, m.post_match.bytesize, m[3]
p b.scan(/[A-Z]/), b.gsub(/[A-Z]/, "_").bytesize, b.sub(/x(\d)/, 'y\1').bytesize
p b.split(/\n/).map(&:bytesize)
p b.index(/9/), b.match?(/x\d\z/)
# a pattern that's UTF-8 by itself raises
[-> { b.gsub(/[^\x00-\x7f]/u, "") }, -> { b.split(/x+/u) }].each do |l|
  p l.call
rescue ArgumentError, EncodingError
  puts "raises"
end
p b.gsub(/[^\x00-\x7f]/n, "").bytesize, "a\u00e9b".gsub(/[^\x00-\x7f]/u, "")
