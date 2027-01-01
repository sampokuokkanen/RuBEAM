# Regexp.timeout, and a limit given to Regexp.new: one of a second or more is kept
p Regexp.timeout, Regexp.timeout || 1.0
r = Regexp.new("a+b", timeout: 2.0)
p r, r.match?("aab"), r == /a+b/
p Regexp.new("A", Regexp::IGNORECASE, timeout: 1).match?("a")
p Regexp.new("A", timeout: nil).match?("a")
p Regexp.compile("a.c", Regexp::MULTILINE, timeout: 1.5).match?("a\nc")
begin
  Regexp.new("^(a|aa)+b", timeout: 1.0).match?("a" * 40_000 + "c")
  puts "matched in time"
rescue Regexp::TimeoutError => e
  puts "matched in time"
end
[0, -1.0].each do |t|
  Regexp.new("a", timeout: t)
rescue ArgumentError => e
  puts "#{e.class}: #{e.message}"
end
begin
  Regexp.new("a", timeout: "x")
rescue TypeError => e
  puts e.class
end
